import PhotosUI
import QuickLook
import SwiftUI

struct ConversationView: View {
    let thread: Conversation
    @ObservedObject var core: MessengerCore

    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var replyTo: Message?
    @State private var editing: Message?
    @State private var translation: TranslationInput?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var previewURL: URL?
    @State private var pendingRemoval: Message?
    @State private var pin = ""
    @State private var showPIN = false
    @State private var working = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if !messages.isEmpty {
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
            .refreshable { await updateMessages(fromServer: true) }
            .onChange(of: messages.last?.id) { _, _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
        .navigationTitle(thread.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if thread.isEncrypted {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Khôi phục lịch sử mã hóa", systemImage: "lock.rotation") { showPIN = true }
                        .disabled(working)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .task {
            await updateMessages(fromServer: true)
            if thread.unreadCount > 0 {
                let _: EmptyReply? = try? await core.request("threads.markRead", params: ["threadID": thread.id])
            }
        }
        .task(id: core.revision) {
            guard !messages.isEmpty || core.revision > 0 else { return }
            await updateMessages(fromServer: false)
        }
        .onChange(of: selectedPhoto) { _, photo in
            guard let photo else { return }
            Task { await sendPhoto(photo) }
        }
        .sheet(item: $translation) { item in
            TranslationView(text: item.text, replaceDraft: item.draft ? { result in
                guard draft == item.text else { return false }
                draft = result
                return true
            } : nil)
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
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label("Gửi ảnh", systemImage: "photo.on.rectangle")
                }
                .labelStyle(.iconOnly)
                .disabled(working || editing != nil || replyTo != nil)
                .padding(.bottom, 8)
                TextField("Tin nhắn", text: $draft, axis: .vertical)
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
                .disabled(working || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
        }
        .background(.regularMaterial)
    }

    @ViewBuilder
    private func bubble(_ message: Message) -> some View {
        if message.isSystem {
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
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if message.isUnsent {
                        Text("Tin nhắn đã thu hồi").italic().foregroundStyle(.secondary)
                    } else {
                        if !message.text.isEmpty { Text(message.text) }
                        ForEach(message.attachments ?? []) { attachment in
                            attachmentView(attachment, message: message)
                        }
                    }
                    if let reactions = message.reactions, !reactions.isEmpty {
                        Text(reactions.map(\.emoji).joined(separator: " ")).font(.caption)
                    }
                }
                .padding(10)
                .background(message.isFromMe ? Color.teal.opacity(0.19) : Color(uiColor: .secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 14))
                .contextMenu {
                    if !message.isUnsent {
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
                                translation = TranslationInput(text: message.text, draft: false)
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
                if message.timestamp > 0 {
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
    private func attachmentView(_ item: Attachment, message: Message) -> some View {
        if item.kind == "link", let url = item.url, url.scheme == "https" {
            Link(item.title ?? url.host ?? "Mở liên kết", destination: url)
        } else if ["image", "gif", "sticker", "video", "audio", "file"].contains(item.kind) {
            Button {
                Task {
                    do {
                        let file: DownloadedFile = try await core.request("media.download", params: ["messageID": message.id, "attachmentID": item.id])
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

    private func updateMessages(fromServer: Bool) async {
        let method = fromServer ? "messages.list" : "messages.stored"
        guard let page: MessagePage = try? await core.request(method, params: ["threadID": thread.id, "limit": max(messages.count, 100)]),
              !Task.isCancelled else { return }
        messages = page.messages ?? []
    }

    private func loadOlder() async {
        guard let first = messages.first else { return }
        working = true
        defer { working = false }
        do {
            let page: MessagePage = try await core.request("messages.list", params: ["threadID": thread.id, "before": first.timestamp, "limit": 50])
            let loaded = (page.messages ?? []).filter { older in !messages.contains { $0.id == older.id } }
            messages.insert(contentsOf: loaded, at: 0)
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
            let status: HistoryStatus = try await core.request("history.restore", params: ["pin": pin])
            guard status.ready else {
                core.issue = "Chưa khôi phục được lịch sử mã hóa."
                return
            }
            let _: HistoryPage = try await core.request("history.fetch", params: ["threadID": thread.id, "limit": 50])
            await updateMessages(fromServer: false)
        } catch {
            core.issue = "Không khôi phục được tin nhắn cũ. Hãy kiểm tra mã PIN Messenger."
        }
    }

    private func send() async {
        let text = draft
        working = true
        defer { working = false }
        var params: [String: Any] = ["threadID": thread.id, "text": text]
        if let editing { params["messageID"] = editing.id }
        if let replyTo { params["replyTo"] = replyTo.id }
        do {
            let _: EmptyReply = try await core.request(editing == nil ? "messages.send" : "messages.edit", params: params)
            if draft == text { draft = "" }
            editing = nil
            replyTo = nil
        } catch {
            core.issue = "Không lưu được tin nhắn. Bản nháp vẫn còn."
        }
    }

    private func sendPhoto(_ photo: PhotosPickerItem) async {
        working = true
        defer {
            working = false
            selectedPhoto = nil
        }
        do {
            guard let data = try await photo.loadTransferable(type: Data.self),
                  let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.88) else {
                core.issue = "Không đọc được ảnh đã chọn."
                return
            }
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".jpg")
            try jpeg.write(to: url, options: .atomic)
            defer { try? FileManager.default.removeItem(at: url) }
            let _: EmptyReply = try await core.request("messages.sendMedia", params: ["threadID": thread.id, "path": url.path])
        } catch {
            core.issue = "Không gửi được ảnh."
        }
    }

    private func perform(_ method: String, params: [String: Any]) {
        Task {
            do {
                let _: EmptyReply = try await core.request(method, params: params.merging(["threadID": thread.id]) { value, _ in value })
            } catch {
                core.issue = "Messenger chưa thực hiện được thao tác này."
            }
        }
    }

    private struct DownloadedFile: Decodable {
        let path: String
    }

    private struct HistoryPage: Decodable {
        let fetched: Int
    }

    private struct TranslationInput: Identifiable {
        let id = UUID()
        let text: String
        let draft: Bool
    }
}
