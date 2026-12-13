import NaturalLanguage
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ConversationView: View {
    @Environment(\.openURL) private var openURL
    let thread: Conversation
    @ObservedObject var core: MessengerCore
    let sessionGeneration: Int64

    private func request<T: Decodable>(_ method: String, params: [String: Any]) async throws -> T {
        try await core.request(method, params: params, expectedGeneration: sessionGeneration)
    }

    private func action(_ method: String, params: [String: Any]) async throws {
        try await core.action(method, params: params, expectedGeneration: sessionGeneration)
    }

    @State private var timeline = ConversationTimeline()
    @State private var isLoadingHistory = true
    @State private var isBackfilling = false
    @State private var hasOlderMessages = false
    @State private var historyIssue: String?

    private var messages: [Message] { timeline.messages }
    @State private var draft = ""
    @FocusState private var composerFocused: Bool
    @State private var replyTo: Message?
    @State private var editing: Message?
    @State private var translation: TranslationInput?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @AppStorage("translation.autoOutgoing") private var autoOutgoing = false
    @AppStorage("translation.outgoingLanguage") private var outgoingLanguage = "ru"
    @State private var translatedDraft: String?
    @State private var translatingOutgoing = false
    @State private var previewURL: URL?
    @State private var pendingRemoval: Message?
    @State private var pin = ""
    @State private var showPIN = false
    @State private var working = false
    @State private var library: ChatLibraryMode?
    @State private var showCustomerNote = false
    @State private var pinnedMessages: [Message] = []
    @State private var showFiles = false
    @State private var outgoingFile: URL?
    @State private var showFileConfirmation = false
    @State private var showPoll = false
    @State private var showRename = false
    @State private var newName = ""
    @State private var accepted = false
    @StateObject private var inventoryService = RoomInventoryService.shared
    @State private var inventorySheet: InventorySheet?
    @State private var roomReference: MarketplaceRoomReference?
    @AppStorage("translation.autoIncoming") private var autoIncoming = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var displayedTranslations: [String: InlineTranslation] = [:]
    @State private var automaticAttempts: [String: String] = [:]
    @State private var translationPanelClosed = 0

    private var currentThread: Conversation { core.inbox.first { $0.id == thread.id } ?? thread }
    private var pinnedIDs: [String] { currentThread.pinnedMessageIDs ?? [] }
    private var customerNote: CustomerNote { core.customerNotes[thread.id] ?? CustomerNote() }
    private var pinnedSummary: String {
        guard let stored = pinnedMessages.first(where: { pinnedIDs.contains($0.id) }) else {
            return "Xem tin đã ghim"
        }
        let message = messages.first { $0.id == stored.id } ?? stored
        if message.isUnsent { return "Tin nhắn đã thu hồi" }
        return message.text.isEmpty ? "Tệp đính kèm" : message.text
    }

    private var isRequest: Bool { !accepted && !(currentThread.requestList ?? "").isEmpty }
    private var sendingRoom: Bool { core.roomDeliveries[thread.id]?.isActive == true }
    private var canSendDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (editing == nil && !selectedPhotos.isEmpty)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if isBackfilling && !messages.isEmpty {
                        ProgressView("Đang tải lịch sử")
                            .font(.footnote)
                    } else if hasOlderMessages && !messages.isEmpty {
                        Button("Tải tin cũ hơn", systemImage: "arrow.up") {
                            Task { await loadOlder() }
                        }
                        .font(.footnote.weight(.semibold))
                        .disabled(working)
                        .padding(.top, 8)
                    }
                    ForEach(messages) { message in
                        bubble(message).id(message.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                composerFocused = false
            })
            .overlay {
                if messages.isEmpty {
                    if isLoadingHistory || isBackfilling {
                        ProgressView("Đang tải tin nhắn")
                    } else {
                        ContentUnavailableView {
                            Label(historyIssue ?? "Chưa có tin nhắn đã đồng bộ", systemImage: "bubble.left.and.bubble.right")
                        } actions: {
                            Button("Tải lại") { Task { await updateMessages(fromServer: true) } }
                            if thread.isEncrypted {
                                Button("Khôi phục bằng PIN") { showPIN = true }
                            }
                        }
                    }
                }
            }
            .overlay {
                FloatingChatTools(translation: openTranslation, inventory: { inventorySheet = .catalog })
            }
            .refreshable { await updateMessages(fromServer: true) }
            .onChange(of: messages.last?.id) { _, _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
        .navigationTitle(currentThread.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.vruBlue.opacity(0.10), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar { chatToolbar }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if !pinnedIDs.isEmpty {
                    Button {
                        composerFocused = false
                        library = .pinned
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "pin.fill")
                                .foregroundStyle(Color.vruBlue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tin đã ghim (\(pinnedIDs.count))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.vruBlue)
                                Text(pinnedSummary)
                                    .font(.subheadline)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                marketplaceBanner
            }
        }
        .task(id: pinnedIDs) {
            guard !pinnedIDs.isEmpty else {
                pinnedMessages = []
                return
            }
            if let page: MessagePage = try? await request("messages.pinned", params: ["threadID": thread.id]),
               !Task.isCancelled {
                pinnedMessages = page.messages ?? []
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isRequest {
                VStack(spacing: 8) {
                    Text("Chấp nhận để trả lời cuộc trò chuyện này.").font(.footnote)
                    Button("Chấp nhận tin nhắn") { Task { await acceptRequest() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(working)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(.regularMaterial)
            } else {
                composer
            }
        }
        .task(id: AutomaticTranslationWork(candidates: automaticCandidates, panelRevision: translationPanelClosed)) { await translateIncoming() }
        .onReceive(core.messageEvents, perform: apply)
        .task {
            await updateMessages(fromServer: false)
            await updateMessages(fromServer: true)
            if thread.unreadCount > 0 && !isRequest {
                let _: EmptyReply? = try? await request("threads.markRead", params: ["threadID": thread.id])
            }
        }
        .task(id: core.accountID) {
            if currentThread.isMarketplace {
                _ = try? await findRoomReference()
            }
        }
        .onChange(of: draft) { _, value in
            if value != translatedDraft { translatedDraft = nil }
        }
        .sheet(item: $translation, onDismiss: { translationPanelClosed += 1 }) { item in
            TranslationView(text: item.text, replaceDraft: item.draft ? { result in
                guard draft == item.text else { return false }
                translatedDraft = result
                draft = result
                return true
            } : nil, showInChat: item.messageID.map { id in
                { value in displayedTranslations[id] = InlineTranslation(source: item.text, value: value) }
            })
        }
        .sheet(item: $inventorySheet) { sheet in
            RoomInventoryView(service: inventoryService, recipient: currentThread.name,
                              reference: sheet == .marketplace ? roomReference : nil,
                              resolveReference: sheet == .marketplace ? { try await findRoomReference() } : nil,
                              send: queueRoomSend)
        }
        .sheet(isPresented: $showCustomerNote) {
            CustomerNoteEditor(customer: currentThread.name, note: customerNote) { note in
                try core.saveCustomerNote(note, threadID: thread.id, expectedGeneration: sessionGeneration)
            }
        }
        .sheet(item: $library) { mode in ChatLibrary(core: core, thread: currentThread, mode: mode) }
        .sheet(isPresented: $showPoll) {
            PollComposer { question, options in
                do {
                    try await action("polls.create", params: ["threadID": thread.id, "text": question, "options": options])
                    return true
                } catch { return false }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item]) { response in
            switch response {
            case .success(let url):
                outgoingFile = url
                showFileConfirmation = true
            case .failure:
                core.issue = "Không chọn được tệp."
            }
        }
        .confirmationDialog(outgoingFile?.lastPathComponent ?? "Gửi tệp", isPresented: $showFileConfirmation, titleVisibility: .visible) {
            Button("Gửi tệp") {
                guard let url = outgoingFile else { return }
                Task { await sendFile(url) }
            }
        }
        .alert("Đổi tên nhóm", isPresented: $showRename) {
            TextField("Tên nhóm", text: $newName)
            Button("Lưu") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { perform("threads.rename", params: ["text": name]) }
            }
            Button("Hủy", role: .cancel) {}
        }
        .quickLookPreview($previewURL)
        .alert("Khôi phục lịch sử mã hóa", isPresented: $showPIN) {
            SecureField("PIN Messenger gồm 6 số", text: $pin).keyboardType(.numberPad)
            Button("Khôi phục") {
                let suppliedPIN = pin
                pin = ""
                Task { await restoreHistory(suppliedPIN) }
            }
            Button("Hủy", role: .cancel) { pin = "" }
        } message: {
            Text("Nhập mã PIN lưu trữ bảo mật của Messenger để tải các tin cũ trong cuộc trò chuyện này.")
        }
        .confirmationDialog("Thu hồi tin nhắn này?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })) {
            Button("Thu hồi", role: .destructive) {
                if let message = pendingRemoval { perform("messages.unsend", params: ["messageID": message.id]) }
                pendingRemoval = nil
            }
        }
    }

    @ViewBuilder
    private var marketplaceBanner: some View {
        if currentThread.isMarketplace {
            Button {
                inventorySheet = .marketplace
            } label: {
                HStack {
                    Label(roomReference.map { "Mã căn · " + $0.code } ?? "Xem căn khách đang hỏi", systemImage: "house")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.vruBlue)
        }
    }

    @ToolbarContentBuilder
    private var chatToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Tìm trong đoạn chat", systemImage: "magnifyingglass") { library = .search }
                Button("Tin đã ghim", systemImage: "pin") { library = .pinned }
                Button("Ghi chú và thẻ khách", systemImage: "note.text") { showCustomerNote = true }
                Button("Ảnh và tệp", systemImage: "photo.on.rectangle") { library = .media }
                if currentThread.isGroup {
                    Button("Thành viên", systemImage: "person.2") { library = .members }
                    Button("Đổi tên nhóm", systemImage: "pencil") {
                        newName = currentThread.name
                        showRename = true
                    }
                }
                if currentThread.isMarketplace {
                    Button("Mở bài Marketplace", systemImage: "storefront") { Task { await openFacebook(listing: true) } }
                }
                Button("Mở chat trên Facebook", systemImage: "arrow.up.right.square") { Task { await openFacebook(listing: false) } }
                if !isRequest {
                    Button(currentThread.isMuted ? "Bật lại thông báo" : "Tắt thông báo", systemImage: currentThread.isMuted ? "bell" : "bell.slash") {
                        perform("threads.mute", params: ["enabled": !currentThread.isMuted])
                    }
                }
                if thread.isEncrypted {
                    Button("Khôi phục lịch sử mã hóa", systemImage: "lock.rotation") { showPIN = true }
                }
            } label: {
                Label("Tùy chọn cuộc trò chuyện", systemImage: "ellipsis.circle")
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if let context = editing ?? replyTo {
                HStack {
                    VStack(alignment: .leading) {
                        Text(editing == nil ? "Đang trả lời" : "Đang chỉnh sửa").font(.caption.bold())
                        Text(context.text).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Hủy", systemImage: "xmark") {
                        if editing != nil { draft = "" }
                        editing = nil
                        replyTo = nil
                    }
                    .labelStyle(.iconOnly)
                }
                .padding([.horizontal, .top], 12)
            }
            roomDeliveryStatus
            if translatingOutgoing || autoOutgoing {
                Label(translatingOutgoing ? "Đang dịch trước khi gửi…" : outgoingTranslationLabel,
                      systemImage: "translate")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            if !selectedPhotos.isEmpty {
                HStack {
                    Label("\(selectedPhotos.count) ảnh đã chọn", systemImage: "photo.on.rectangle")
                    Spacer()
                    Button("Bỏ ảnh") { selectedPhotos.removeAll() }
                        .disabled(working)
                }
                .font(.subheadline)
                .padding([.horizontal, .top], 12)
            }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images) {
                    Label("Chọn tối đa 10 ảnh", systemImage: "photo.on.rectangle")
                }
                .labelStyle(.iconOnly)
                .disabled(working || sendingRoom || editing != nil || replyTo != nil)
                .padding(.bottom, 8)
                Menu {
                    Button("Gửi tệp hoặc video", systemImage: "paperclip") { showFiles = true }
                    if thread.isGroup && !thread.isEncrypted {
                        Button("Tạo bình chọn", systemImage: "chart.bar.xaxis") { showPoll = true }
                    }
                } label: {
                    Label("Thêm nội dung", systemImage: "plus.circle")
                        .labelStyle(.iconOnly)
                }
                .disabled(working || sendingRoom || editing != nil || replyTo != nil)
                .padding(.bottom, 8)
                TextField("Tin nhắn", text: $draft, axis: .vertical)
                    .focused($composerFocused)
                    .lineLimit(1...5)
                    .padding(10)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16))
                Button("Dịch bản nháp", systemImage: "translate") {
                    translation = TranslationInput(text: draft, draft: true)
                }
                .labelStyle(.iconOnly)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .padding(.bottom, 8)
                Button {
                    Task { await send() }
                } label: {
                    Label(editing == nil ? "Gửi" : "Lưu chỉnh sửa", systemImage: editing == nil ? "arrow.up.circle.fill" : "checkmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title)
                }
                .disabled(working || sendingRoom || !canSendDraft)
            }
            .padding(12)
        }
        .background(.regularMaterial)
    }

    @ViewBuilder
    private func bubble(_ message: Message) -> some View {
        if message.isSystem && !(message.attachments ?? []).contains(where: { $0.poll != nil }) {
            Text(message.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: message.isFromMe ? .trailing : .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    if let quote = message.replyTo {
                        Label(quote.text, systemImage: "arrowshape.turn.up.left")
                            .font(.caption)
                            .foregroundStyle(message.isFromMe ? Color.white.opacity(0.88) : Color.secondary)
                            .lineLimit(2)
                    }
                    if message.isUnsent {
                        Text("Tin nhắn đã thu hồi").italic()
                    } else {
                        if !message.text.isEmpty { Text(message.text) }
                        messageAttachments(message)
                    }
                    if let translation = displayedTranslations[message.id], translation.source == message.text, !message.isUnsent {
                        Divider()
                        Text(translation.value)
                            .accessibilityLabel("Bản dịch: " + translation.value)
                    }
                    if let reactions = message.reactions, !reactions.isEmpty {
                        Text(reactions.map(\.emoji).joined(separator: " ")).font(.caption)
                    }
                }
                .padding(10)
                .foregroundStyle(message.isFromMe ? Color.white : Color.primary)
                .tint(message.isFromMe ? Color.white : Color.vruBlue)
                .background(message.isFromMe ? Color.vruBlue : Color(uiColor: .secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 14))
                .contextMenu {
                    if !message.isUnsent && !isRequest && !message.id.hasPrefix("pending:") {
                        let pinned = currentThread.pinnedMessageIDs?.contains(message.id) ?? false
                        Button(pinned ? "Bỏ ghim trên máy" : "Ghim trên máy", systemImage: pinned ? "pin.slash" : "pin") {
                            perform("messages.setPinned", params: ["messageID": message.id, "pinned": !pinned])
                        }
                        Button("Trả lời", systemImage: "arrowshape.turn.up.left") {
                            if editing != nil { draft = "" }
                            editing = nil
                            replyTo = message
                        }
                        Menu("Thả cảm xúc", systemImage: "face.smiling") {
                            ForEach(["👍", "❤️", "😂", "😮", "😢", "😡"], id: \.self) { emoji in
                                Button(emoji) { perform("messages.react", params: ["messageID": message.id, "emoji": emoji]) }
                            }
                        }
                        if !message.text.isEmpty {
                            Button("Dịch tin nhắn", systemImage: "translate") {
                                translation = TranslationInput(text: message.text, draft: false, messageID: message.id)
                            }
                            Button("Sao chép", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
                            if message.isFromMe {
                                Button("Chỉnh sửa", systemImage: "pencil") {
                                    replyTo = nil
                                    editing = message
                                    draft = message.text
                                }
                            }
                        }
                        if message.isFromMe {
                            Button("Thu hồi", systemImage: "arrow.uturn.backward", role: .destructive) { pendingRemoval = message }
                        }
                    }
                }
                if message.status == "pending" {
                    Text("Đang gửi…").font(.caption2).foregroundStyle(.secondary)
                } else if message.status == "failed" {
                    Text("Gửi thất bại").font(.caption2).foregroundStyle(.red)
                } else if message.timestamp > 0 {
                    Text(Date(timeIntervalSince1970: Double(message.timestamp) / 1000).formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: message.isFromMe ? .trailing : .leading)
            .padding(message.isFromMe ? .leading : .trailing, 38)
        }
    }

    @ViewBuilder
    private func messageAttachments(_ message: Message) -> some View {
        let attachments = message.attachments ?? []
        let photos = attachments.filter(\.isImage)
        if photos.count > 1 {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                ForEach(photos) { photo in
                    inlinePhoto(photo, message: message, height: 100)
                }
            }
            .frame(width: 212)
        } else if let photo = photos.first {
            inlinePhoto(photo, message: message, height: photo.kind == "sticker" ? 120 : 180)
                .frame(maxWidth: photo.kind == "sticker" ? 120 : 212)
        }
        ForEach(attachments.filter { !$0.isImage }) { item in
            attachmentView(item, message: message)
        }
    }

    private func inlinePhoto(_ item: Attachment, message: Message, height: CGFloat) -> some View {
        InlineChatPhoto(item: item, messageID: message.id, height: height, core: core, sessionGeneration: sessionGeneration) { file in
            previewURL = file
        }
    }

    @ViewBuilder
    private func attachmentView(_ item: Attachment, message: Message) -> some View {
        if let poll = item.poll {
            pollView(poll)
        } else if item.kind == "link", let url = item.url, url.scheme == "https" {
            Link(item.title ?? url.host ?? "Mở liên kết", destination: url)
        } else if ["image", "gif", "sticker", "video", "audio", "file"].contains(item.kind) {
            Button {
                Task {
                    do {
                        let file: DownloadedFile = try await request("media.download", params: ["messageID": message.id, "attachmentID": item.id])
                        previewURL = URL(fileURLWithPath: file.path)
                    } catch {
                        core.issue = "Không tải được tệp đính kèm."
                    }
                }
            } label: {
                if ["image", "gif", "sticker", "video"].contains(item.kind),
                   let url = item.previewURL ?? item.url, url.scheme == "https" {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFit().frame(maxWidth: 235, maxHeight: 240) }
                        else { Label(item.filename ?? "Mở ảnh hoặc video", systemImage: "photo") }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                } else {
                    Label(item.filename ?? "Mở tệp đính kèm", systemImage: "paperclip")
                }
            }
        } else {
            Label(item.title ?? "Nội dung đính kèm", systemImage: "paperclip").foregroundStyle(.secondary)
        }
    }

    private func pollView(_ poll: MessengerPoll) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(poll.question ?? "Bình chọn", systemImage: "chart.bar.xaxis")
                .font(.subheadline.bold())
            ForEach(poll.options ?? []) { option in
                Button {
                    var selected = (poll.options ?? []).filter { $0.voted == true }.map(\.id)
                    if selected.contains(option.id) { selected.removeAll { $0 == option.id } }
                    else { selected.append(option.id) }
                    perform("polls.vote", params: ["pollID": poll.id, "selected": selected])
                } label: {
                    HStack {
                        Image(systemName: option.voted == true ? "checkmark.circle.fill" : "circle")
                        Text(option.text)
                        Spacer()
                        Text(String(option.voteCount)).monospacedDigit()
                    }
                    .font(.footnote)
                }
                .disabled(isRequest || poll.isComplete != true || option.id.isEmpty)
            }
        }
    }

    private func acceptRequest() async {
        working = true
        defer { working = false }
        do {
            try await action("requests.accept", params: ["threadID": thread.id])
            accepted = true
        } catch {
            core.issue = "Chưa chấp nhận được tin nhắn."
        }
    }

    private func openFacebook(listing: Bool) async {
        do {
            let address: BrowserAddress = try await request(listing ? "threads.marketplaceListing" : "threads.browserPath", params: ["threadID": thread.id])
            let target = listing ? address.url : address.path.map { "https://www.facebook.com" + $0 }
            guard let target, let url = URL(string: target), url.scheme == "https",
                  let host = url.host?.lowercased(), host == "facebook.com" || host.hasSuffix(".facebook.com") else {
                core.issue = "Không tìm thấy liên kết Facebook."
                return
            }
            openURL(url)
        } catch {
            core.issue = "Không mở được liên kết Facebook."
        }
    }

    private struct InlineTranslation {
        let source: String
        let value: String
    }

    private struct AutomaticTranslationWork: Equatable {
        let candidates: [TranslationCandidate]
        let panelRevision: Int
    }

    private struct TranslationCandidate: Equatable {
        let id: String
        let text: String
    }

    private var automaticCandidates: [TranslationCandidate] {
        guard autoIncoming, scenePhase == .active, translation == nil else { return [] }
        return messages.reversed().lazy.filter {
            !$0.isFromMe && !$0.isSystem && !$0.isUnsent && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.prefix(20).map { TranslationCandidate(id: $0.id, text: $0.text) }
    }

    private func translateIncoming() async {
        guard let code = TranslationAccessCode.read(), !code.isEmpty else { return }
        for candidate in automaticCandidates {
            guard !Task.isCancelled else { return }
            guard automaticAttempts[candidate.id] != candidate.text,
                  displayedTranslations[candidate.id]?.source != candidate.text else { continue }
            if NLLanguageRecognizer.dominantLanguage(for: candidate.text) == .vietnamese {
                automaticAttempts[candidate.id] = candidate.text
                continue
            }
            do {
                let value = try await VRUTranslation.translate(candidate.text, language: "vi", code: code)
                try Task.checkCancellation()
                automaticAttempts[candidate.id] = candidate.text
                if value.caseInsensitiveCompare(candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame,
                   displayedTranslations[candidate.id]?.source != candidate.text {
                    displayedTranslations[candidate.id] = InlineTranslation(source: candidate.text, value: value)
                }
            } catch {
                if !Task.isCancelled { automaticAttempts[candidate.id] = candidate.text }
                return
            }
        }
    }

    private func openTranslation() {
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            translation = TranslationInput(text: draft, draft: true)
        } else if let message = messages.last(where: { !$0.isFromMe && !$0.isSystem && !$0.isUnsent && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            translation = TranslationInput(text: message.text, draft: false, messageID: message.id)
        } else {
            translation = TranslationInput(text: "", draft: false)
        }
    }

    private func findRoomReference() async throws -> MarketplaceRoomReference? {
        guard let accountID = core.accountID else { return nil }
        let address: BrowserAddress? = try? await request("threads.browserPath", params: ["threadID": thread.id])
        let path: String? = address?.path
        let browserID = path.flatMap { $0.split(separator: "/").last.map { String($0) } }
        let ids = Set<String>([thread.id, browserID].compactMap { value in
            guard let value, !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return value
        })
        try await inventoryService.restore()
        if let reference = try? await inventoryService.marketplaceReference(accountID: accountID, threadIDs: ids) {
            try Task.checkCancellation()
            roomReference = reference
            return reference
        }
        let reference = try await inventoryService.literalMarketplaceCode(in: currentThread.name)
        try Task.checkCancellation()
        roomReference = reference
        return reference
    }

    @ViewBuilder
    private var roomDeliveryStatus: some View {
        if let delivery = core.roomDeliveries[thread.id] {
            switch delivery {
            case .active(let message):
                ProgressView(message)
                    .font(.caption)
                    .padding(.top, 8)
            case .failed(let message, let recoverableText):
                VStack(alignment: .leading, spacing: 5) {
                    Text(message).font(.caption).foregroundStyle(.red)
                    HStack {
                        if !recoverableText.isEmpty {
                            Button("Sao chép nội dung") { UIPasteboard.general.string = recoverableText }
                        }
                        Spacer()
                        Button("Đóng") { core.roomDeliveries[thread.id] = nil }
                    }
                    .font(.caption)
                }
                .padding([.top, .horizontal], 12)
            }
        }
    }

    private func queueRoomSend(_ text: String, room: InventoryRoom, indices: [Int]) -> Bool {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard core.state == "connected", let accountID = core.accountID,
              !working, !sendingRoom, !isRequest, !content.isEmpty || !indices.isEmpty else { return false }
        core.roomDeliveries[thread.id] = .active("Đang chuẩn bị gửi phòng…")
        Task { await sendRoom(content, room: room, indices: indices, accountID: accountID) }
        return true
    }

    private func validateRoomSession(_ accountID: String) throws {
        guard core.generation == sessionGeneration, core.accountID == accountID, core.state == "connected" else {
            throw RoomInventoryService.Problem("Kết nối Messenger đã thay đổi trong lúc gửi phòng.")
        }
    }

    private func sendRoom(_ content: String, room: InventoryRoom, indices: [Int], accountID: String) async {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        var albumSent = false
        var preparedText = content
        do {
            preparedText = try await outgoingText(content)
            try validateRoomSession(accountID)
            if !indices.isEmpty {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var paths: [String] = []
                var total = 0
                for (position, index) in indices.enumerated() {
                    try validateRoomSession(accountID)
                    core.roomDeliveries[thread.id] = .active("Đang chuẩn bị ảnh \(position + 1)/\(indices.count)…")
                    let data = try await inventoryService.photo(roomID: room.id, index: index)
                    guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) else {
                        throw RoomInventoryService.Problem("Không đọc được ảnh phòng.")
                    }
                    total += jpeg.count
                    guard total <= 25 * 1024 * 1024 else {
                        throw RoomInventoryService.Problem("Tổng ảnh vượt 25 MB. Hãy chọn ít ảnh hơn.")
                    }
                    let file = folder.appending(path: "room-\(index + 1).jpg")
                    try jpeg.write(to: file, options: .atomic)
                    paths.append(file.path)
                }
                try validateRoomSession(accountID)
                core.roomDeliveries[thread.id] = .active("Đang gửi \(paths.count) ảnh…")
                try await action("messages.sendMedia", params: ["threadID": thread.id, "paths": paths])
                albumSent = true
            }
            try validateRoomSession(accountID)
            if !preparedText.isEmpty {
                core.roomDeliveries[thread.id] = .active("Đang gửi thông tin phòng…")
                try await action("messages.send", params: ["threadID": thread.id, "text": preparedText])
            }
            if core.generation == sessionGeneration, core.accountID == accountID { core.roomDeliveries[thread.id] = nil }
        } catch {
            guard core.generation == sessionGeneration, core.accountID == accountID else { return }
            let message: String
            if albumSent {
                message = "Album đã được chuyển cho Messenger. Chưa xác nhận phần văn bản. Kiểm tra hội thoại trước khi gửi lại."
            } else if let problem = error as? RoomInventoryService.Problem {
                message = problem.localizedDescription
            } else {
                message = "Chưa xác nhận gửi phòng. Kiểm tra hội thoại trước khi gửi lại."
            }
            core.roomDeliveries[thread.id] = .failed(message: message, recoverableText: preparedText)
        }
    }

    private func sendFile(_ url: URL) async {
        working = true
        defer {
            working = false
            outgoingFile = nil
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize, size <= 25 * 1024 * 1024 else {
                core.issue = "Chỉ gửi được tệp tối đa 25 MB trong bản này."
                return
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let local = folder.appending(path: url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: local)
            try await action("messages.sendMedia", params: ["threadID": thread.id, "path": local.path])
        } catch {
            core.issue = "Chưa gửi được tệp."
        }
    }

    private func apply(_ event: ConversationEvent) {
        switch event {
        case .message(let message) where message.threadID == thread.id:
            timeline.upsert(message)
            historyIssue = nil
        case .removed(let removal) where removal.threadID == thread.id:
            timeline.remove(removal.messageID)
        case .resolved(let resolution) where resolution.threadID == thread.id:
            timeline.resolve(resolution)
        case .history(let activity) where activity.threadID == thread.id:
            isBackfilling = activity.running
            historyIssue = activity.error == nil ? nil : "Chưa tải được lịch sử"
        default:
            break
        }
    }

    private func updateMessages(fromServer: Bool) async {
        if fromServer {
            isLoadingHistory = true
            historyIssue = nil
        }
        defer { if fromServer { isLoadingHistory = false } }
        let method = fromServer ? "messages.list" : "messages.stored"
        do {
            let page: MessagePage = try await request(method, params: ["threadID": thread.id, "limit": max(messages.count, 100)])
            try Task.checkCancellation()
            timeline.mergeStored(page.messages ?? [])
            if fromServer { hasOlderMessages = page.hasMore ?? false }
        } catch {
            if fromServer && !Task.isCancelled { historyIssue = "Chưa tải được lịch sử" }
        }
    }

    private func loadOlder() async {
        guard let first = messages.first(where: { !$0.id.hasPrefix("pending:") }) else { return }
        working = true
        defer { working = false }
        do {
            let page: MessagePage = try await request("messages.list", params: ["threadID": thread.id, "before": first.timestamp, "limit": 50])
            timeline.mergeStored(page.messages ?? [])
            hasOlderMessages = page.hasMore ?? false
        } catch {
            core.issue = "Không tải được tin cũ."
        }
    }

    private func restoreHistory(_ pin: String) async {
        guard pin.utf8.count == 6, pin.utf8.allSatisfy({ (48...57).contains($0) }) else {
            core.issue = "PIN Messenger phải gồm 6 chữ số."
            return
        }
        working = true
        defer { working = false }
        do {
            let status: HistoryStatus = try await request("history.restore", params: ["pin": pin])
            guard status.ready else {
                core.issue = "Chưa khôi phục được lịch sử mã hóa."
                return
            }
            let _: HistoryPage = try await request("history.fetch", params: ["threadID": thread.id, "limit": 50])
            await updateMessages(fromServer: false)
        } catch {
            core.issue = "Không khôi phục được tin nhắn cũ. Hãy kiểm tra mã PIN Messenger."
        }
    }

    private var outgoingTranslationLabel: String {
        let language = outgoingLanguage == "en" ? "tiếng Anh" : outgoingLanguage == "vi" ? "tiếng Việt" : "tiếng Nga"
        return "Tự dịch khi gửi · " + language
    }

    private func outgoingText(_ text: String, alreadyTranslated: Bool = false) async throws -> String {
        guard autoOutgoing, !alreadyTranslated, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue != outgoingLanguage else { return text }
        guard let code = TranslationAccessCode.read(), !code.isEmpty else {
            throw RoomInventoryService.Problem("Mở công cụ Dịch và dùng mã VRUGram một lần trước khi bật tự dịch khi gửi.")
        }
        translatingOutgoing = true
        defer { translatingOutgoing = false }
        do {
            return try await VRUTranslation.translate(text, language: outgoingLanguage, code: code)
        } catch {
            throw RoomInventoryService.Problem("Chưa dịch được nội dung. Hãy kiểm tra mã VRUGram hoặc thử lại.")
        }
    }

    private func send() async {
        guard !working, !sendingRoom, canSendDraft else { return }
        let text = draft
        let photos = selectedPhotos
        let editID = editing?.id
        let replyID = replyTo?.id
        working = true
        defer { working = false }
        do {
            let outgoing = try await outgoingText(text, alreadyTranslated: translatedDraft == text)
            if !photos.isEmpty && editID == nil {
                try await sendPhotos(photos)
                selectedPhotos.removeAll()
            }
            if !outgoing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                var params: [String: Any] = ["threadID": thread.id, "text": outgoing]
                if let editID { params["messageID"] = editID }
                if let replyID { params["replyTo"] = replyID }
                try await action(editID == nil ? "messages.send" : "messages.edit", params: params)
            }
            if draft == text { draft = ""; translatedDraft = nil }
            editing = nil
            replyTo = nil
        } catch let problem as RoomInventoryService.Problem {
            core.issue = problem.localizedDescription
        } catch {
            core.issue = "Chưa xác nhận gửi. Hãy kiểm tra hội thoại trước khi gửi lại."
        }
    }

    private func sendPhotos(_ photos: [PhotosPickerItem]) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var paths: [String] = []
        var total = 0
        for (index, photo) in photos.enumerated() {
            guard let data = try await photo.loadTransferable(type: Data.self),
                  let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.85) else {
                throw RoomInventoryService.Problem("Không đọc được ảnh \(index + 1) đã chọn.")
            }
            total += jpeg.count
            guard total <= 25 * 1024 * 1024 else {
                throw RoomInventoryService.Problem("Tổng ảnh vượt 25 MB. Hãy chọn ít ảnh hơn.")
            }
            let url = folder.appending(path: "photo-\(index + 1).jpg")
            try jpeg.write(to: url, options: .atomic)
            paths.append(url.path)
        }
        try await action("messages.sendMedia", params: ["threadID": thread.id, "paths": paths])
    }

    private func perform(_ method: String, params: [String: Any]) {
        Task {
            do {
                let _: EmptyReply = try await request(method, params: params.merging(["threadID": thread.id]) { value, _ in value })
            } catch {
                core.issue = "Messenger chưa thực hiện được thao tác này."
            }
        }
    }

    private struct BrowserAddress: Decodable {
        let url: String?
        let path: String?
    }

    private struct HistoryPage: Decodable {
        let fetched: Int
    }

    private enum InventorySheet: String, Identifiable {
        case catalog, marketplace
        var id: Self { self }
    }

    private struct TranslationInput: Identifiable {
        let id = UUID()
        let text: String
        let draft: Bool
        var messageID: String? = nil
    }
}
