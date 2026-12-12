import SwiftUI

struct RoomInventoryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var service: RoomInventoryService
    let recipient: String
    var reference: MarketplaceRoomReference? = nil
    var resolveReference: (() async throws -> MarketplaceRoomReference?)? = nil
    let send: (String, InventoryRoom, [Int]) async -> RoomSendResult

    @State private var connected = false
    @State private var busy = true
    @State private var sending = false
    @State private var issue: String?
    @State private var username = ""
    @State private var password = ""
    @State private var otp = ""
    @State private var requiresOTP = false
    @State private var salesBase = ""
    @State private var salesCode = ""
    @State private var salesPassword = ""
    @State private var query = ""
    @State private var area = ""
    @State private var areas: [String] = []
    @State private var bedrooms = -1
    @State private var availableOnly = false
    @State private var minRent = ""
    @State private var maxRent = ""
    @State private var rooms: [InventoryRoom] = []
    @State private var nextOffset: Int?
    @State private var selected: InventoryRoom?
    @State private var previewCode = ""
    @State private var historyCode: String?
    @State private var photoSelection: Set<Int> = []
    @State private var roomText = ""
    @State private var language = "vi"
    @State private var reviewingSend = false
    @State private var albumSent = false
    @State private var confirmSend = false
    @State private var expandedPhoto: InventoryRoom.Photo?

    var body: some View {
        NavigationStack {
            Form {
                if let issue { Text(issue).foregroundStyle(.red) }
                if busy || sending { ProgressView(sending ? "Đang gửi…" : "Đang tải…") }
                if !busy || connected {
                    if !service.signedIn {
                        signIn
                    } else if !connected {
                        salesLogin
                    } else if let selected {
                        details(selected)
                    } else if reference != nil || resolveReference != nil {
                        previewLookup
                    } else {
                        catalog
                    }
                }
            }
            .disabled(sending)
            .navigationTitle(selected == nil && resolveReference == nil && reference == nil ? "Kho phòng" : "Xem căn hộ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }.disabled(sending)
                }
            }
            .task { await initialize() }
            .interactiveDismissDisabled(sending)
            .sheet(item: $expandedPhoto) { photo in
                if let selected {
                    NavigationStack {
                        InventoryPhotoView(service: service, roomID: selected.id, index: photo.index, fit: true)
                            .padding()
                            .navigationTitle("Ảnh căn hộ")
                            .toolbar { Button("Đóng") { expandedPhoto = nil } }
                    }
                }
            }
            .confirmationDialog("Gửi vào cuộc trò chuyện với \(recipient)?", isPresented: $confirmSend, titleVisibility: .visible) {
                Button("Gửi vào hội thoại") { Task { await submitRoom() } }
            }
        }
    }

    private var signIn: some View {
        Section("Tài khoản web VRUSpeed") {
            TextField("Tên đăng nhập", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Mật khẩu", text: $password)
            if requiresOTP { TextField("Mã xác minh", text: $otp).keyboardType(.numberPad) }
            Button("Đăng nhập kho phòng") {
                Task {
                    await work {
                        requiresOTP = !(try await service.login(username: username, password: password, code: otp))
                        if !requiresOTP {
                            password = ""
                            otp = ""
                            try await readConnection()
                        }
                    }
                }
            }
            .disabled(username.isEmpty || password.isEmpty || (requiresOTP && otp.isEmpty))
        }
        .disabled(busy)
    }

    private var salesLogin: some View {
        Section("Kết nối kho Sales") {
            TextField("Địa chỉ Sales API", text: $salesBase).keyboardType(.URL).textInputAutocapitalization(.never)
            TextField("Mã Sales / email", text: $salesCode).textInputAutocapitalization(.never)
            SecureField("Mật khẩu Sales", text: $salesPassword)
            Button("Kết nối") {
                Task {
                    await work {
                        let result = try await service.connect(base: salesBase, code: salesCode, password: salesPassword)
                        salesPassword = ""
                        connected = result.connected
                        if connected { try await loadInitialContent() }
                    }
                }
            }.disabled(salesBase.isEmpty || salesCode.isEmpty || salesPassword.isEmpty)
        }
        .disabled(busy)
    }

    private var previewLookup: some View {
        Section("Căn khách đang hỏi") {
            TextField("Mã căn", text: $previewCode)
                .textInputAutocapitalization(.characters)

            Button("Xem trước", systemImage: "house") {
                Task { await work { try await lookupPreview() } }
            }
            .disabled(previewCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .disabled(busy)
    }

    private var catalog: some View {
        Group {
            Section("Tìm phòng") {
                TextField("Mã căn, tên hoặc khu vực", text: $query)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                Picker("Khu vực", selection: $area) {
                    Text("Tất cả").tag("")
                    ForEach(areas, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: area) { _, _ in Task { await search() } }
                Button("Tìm / tải lại", systemImage: "magnifyingglass") { Task { await search() } }
                DisclosureGroup("Bộ lọc") {
                    Toggle("Chỉ phòng còn trống", isOn: $availableOnly)
                    Picker("Phòng ngủ", selection: $bedrooms) {
                        Text("Tất cả").tag(-1)
                        Text("Studio").tag(0)
                        Text("1 phòng ngủ").tag(1)
                        Text("2 phòng ngủ").tag(2)
                        Text("3 phòng ngủ trở lên").tag(3)
                    }
                    TextField("Giá từ (triệu/tháng)", text: $minRent).keyboardType(.decimalPad)
                    TextField("Giá đến (triệu/tháng)", text: $maxRent).keyboardType(.decimalPad)
                }
            }
            Section("Kết quả") {
                if filteredRooms.isEmpty && !busy { Text("Chưa có phòng phù hợp trên các trang đã tải.").foregroundStyle(.secondary) }
                ForEach(filteredRooms) { room in
                    Button {
                        Task { await work { select(try await service.detail(room.id)) } }
                    } label: {
                        RoomInventoryRow(service: service, room: room)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(.init(top: 10, leading: 14, bottom: 10, trailing: 14))
                }
                if let nextOffset {
                    Button("Tải thêm phòng") { Task { await work { try await loadPage(offset: nextOffset) } } }
                }
            }
        }
        .disabled(busy)
    }

    @ViewBuilder
    private func details(_ room: InventoryRoom) -> some View {
        Section {
            Button(reference != nil || resolveReference != nil ? "Đổi mã căn" : "Về kho phòng", systemImage: "chevron.left") {
                selected = nil
                reviewingSend = false
            }
            Text(room.title).font(.headline)
            if !room.code.isEmpty { Text(room.code).font(.caption.bold()).foregroundStyle(Color.vruBlue) }
            if historyCode == room.code { Text("Tham chiếu từ lịch sử đăng").font(.footnote).foregroundStyle(.secondary) }
            RoomAvailability(room: room)
            Text(room.rent).font(.title3.bold()).foregroundStyle(Color.vruBlue)
            if !room.area.isEmpty { Text(room.area) }
            if !room.specifications.isEmpty { Text(room.specifications) }
        }
        if !room.photos.isEmpty {
            Section(reviewingSend ? "Ảnh gửi kèm · \(photoSelection.count)/10" : "Ảnh căn hộ") {
                if reviewingSend {
                    Button("Bỏ chọn ảnh") { photoSelection = [] }.disabled(albumSent)
                }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(room.photos) { photo in
                            VStack {
                                Button { expandedPhoto = photo } label: {
                                    InventoryPhotoView(service: service, roomID: room.id, index: photo.index)
                                        .frame(width: 122, height: 90).clipped()
                                        .clipShape(.rect(cornerRadius: 10))
                                }.buttonStyle(.plain).accessibilityLabel("Xem ảnh \(photo.index + 1)")
                                if reviewingSend {
                                    Button {
                                        if !photoSelection.insert(photo.index).inserted { photoSelection.remove(photo.index) }
                                    } label: {
                                        Image(systemName: photoSelection.contains(photo.index) ? "checkmark.circle.fill" : "circle")
                                            .frame(width: 38, height: 32)
                                    }
                                    .accessibilityLabel(photoSelection.contains(photo.index) ? "Bỏ ảnh \(photo.index + 1)" : "Chọn ảnh \(photo.index + 1)")
                                    .buttonStyle(.plain)
                                    .disabled(albumSent || (!photoSelection.contains(photo.index) && photoSelection.count >= 10))
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        if reviewingSend {
            Section("Gửi cho \(recipient)") {
                if !albumSent {
                    Picker("Nội dung theo ngôn ngữ", selection: $language) {
                        Text("Tiếng Việt").tag("vi")
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                    }
                    .onChange(of: language) { _, value in roomText = room.shareText(language: value) }
                }
                TextEditor(text: $roomText).frame(minHeight: 120).accessibilityLabel("Nội dung gửi khách")
                Button(albumSent ? "Gửi tiếp phần văn bản" : "Gửi phòng", systemImage: "paperplane") { confirmSend = true }
                    .disabled(roomText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (albumSent || photoSelection.isEmpty))
            }
        } else {
            ForEach(["vi", "en", "ru"], id: \.self) { lang in
                if let text = room.fields[lang == "vi" ? "description" : "description_" + lang], !text.isEmpty {
                    Section(lang == "vi" ? "Thông tin chi tiết" : lang == "en" ? "English" : "Русский") {
                        Text(text).textSelection(.enabled)
                    }
                }
            }
            Button("Soạn tin gửi khách", systemImage: "paperplane") { reviewingSend = true }
        }
    }

    private var filteredRooms: [InventoryRoom] {
        let minimum = Double(minRent.replacingOccurrences(of: ",", with: ".")).map { $0 * 1_000_000 }
        let maximum = Double(maxRent.replacingOccurrences(of: ",", with: ".")).map { $0 * 1_000_000 }
        return rooms.filter { room in
            if availableOnly && room.available != true { return false }
            if bedrooms >= 0 && (bedrooms == 3 ? (room.bedrooms ?? -1) < 3 : room.bedrooms != bedrooms) { return false }
            if let minimum, (room.price ?? 0) < minimum { return false }
            if let maximum, (room.price ?? .infinity) > maximum { return false }
            return true
        }
    }

    private func initialize() async {
        await work {
            do { try await service.restore() }
            catch {
                if let problem = error as? RoomInventoryService.Problem, problem.requiresLogin { return }
                throw error
            }
            try await readConnection()
        }
    }

    private func readConnection() async throws {
        let connection = try await service.status()
        salesBase = connection.base ?? ""
        connected = connection.connected
        if connected { try await loadInitialContent() }
    }

    private func loadInitialContent() async throws {
        if reference != nil || resolveReference != nil {
            let match: MarketplaceRoomReference?
            if let reference { match = reference }
            else { match = try await resolveReference?() }
            previewCode = match?.code ?? ""
            historyCode = match?.source == "history_title" ? match?.code : nil
            if !previewCode.isEmpty { try await lookupPreview() }
        } else {
            try await loadPage(offset: 0)
        }
    }

    private func lookupPreview() async throws {
        select(try await service.preview(code: previewCode))
    }

    private func search() async { await work { try await loadPage(offset: 0) } }

    private func loadPage(offset: Int) async throws {
        let page = try await service.list(query: query, area: area, offset: offset)
        if offset == 0 { rooms = [] }
        var known = Set(rooms.map(\.id))
        rooms.append(contentsOf: page.rooms.filter { known.insert($0.id).inserted })
        areas = page.areas ?? areas
        nextOffset = page.more ? offset + 20 : nil
    }

    private func select(_ room: InventoryRoom) {
        selected = room
        photoSelection = Set(room.photos.prefix(10).map(\.index))
        language = "vi"
        roomText = room.shareText(language: "vi")
        albumSent = false
    }

    private func submitRoom() async {
        guard let selected, !sending else { return }
        sending = true
        defer { sending = false }
        let result = await send(roomText, selected, albumSent ? [] : photoSelection.sorted())
        switch result {
        case .sent: dismiss()
        case .albumOnly:
            albumSent = true
            issue = "Ảnh đã gửi. Văn bản chưa gửi được. Bạn có thể gửi tiếp phần văn bản."
        case .failed(let message): issue = message
        }
    }

    private func work(_ operation: () async throws -> Void) async {
        busy = true
        issue = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError {}
        catch { issue = error.localizedDescription }
    }
}

enum RoomSendResult {
    case sent
    case albumOnly
    case failed(String)
}

private struct RoomInventoryRow: View {
    let service: RoomInventoryService
    let room: InventoryRoom

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            thumbnail
                .frame(width: 76, height: 84)
                .background(Color.vruBlue.opacity(0.08))
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if !room.code.isEmpty {
                    Text(room.code)
                        .font(.caption.weight(.semibold).monospaced())
                        .foregroundStyle(Color.vruBlue)
                }
                Text(room.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                Text(room.rent)
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.vruBlue)
                let subtitle = [room.area, room.specifications].filter { !$0.isEmpty }.joined(separator: " · ")
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                }
                RoomAvailability(room: room)
            }
            Spacer(minLength: 2)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let photo = room.photos.first {
            InventoryPhotoView(service: service, roomID: room.id, index: photo.index)
        } else {
            Image(systemName: "building.2")
                .font(.title3)
                .foregroundStyle(Color.vruBlue)
        }
    }
}

private struct RoomAvailability: View {
    let room: InventoryRoom
    var body: some View {
        Label(room.available == true ? "Còn trống" : room.available == false ? "Không còn trống" : "Chưa rõ tình trạng",
              systemImage: room.available == true ? "checkmark.circle" : "info.circle")
            .font(.footnote)
            .foregroundStyle(room.available == true ? Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark ? UIColor.systemGreen : UIColor(red: 0.10, green: 0.43, blue: 0.25, alpha: 1)
            }) : Color.secondary)
    }
}

private struct InventoryPhotoView: View {
    let service: RoomInventoryService
    let roomID: String
    let index: Int
    var fit = false
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            } else if failed {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(roomID)/\(index)") {
            do {
                let data = try await service.photo(roomID: roomID, index: index)
                try Task.checkCancellation()
                image = UIImage(data: data)
                failed = image == nil
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
