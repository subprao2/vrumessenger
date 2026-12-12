import QuickLook
import SwiftUI

enum ChatLibraryMode: String, Identifiable {
    case search = "Tìm trong đoạn chat"
    case pinned = "Tin đã ghim"
    case media = "Ảnh và tệp"
    case members = "Thành viên"

    var id: Self { self }
}

struct ChatLibrary: View {
    @Environment(\.dismiss) private var dismiss
    let core: MessengerCore
    let thread: Conversation
    let mode: ChatLibraryMode
    @State private var query = ""
    @State private var messages: [Message] = []
    @State private var isLoading = false
    @State private var issue: String?
    @State private var preview: URL?

    var body: some View {
        NavigationStack {
            Group {
                if mode == .members {
                    List(thread.participants ?? []) { person in
                        HStack(spacing: 12) {
                            MessengerAvatar(name: person.name, url: person.avatarURL, size: 38)
                            Text(person.name)
                        }
                    }
                    .overlay {
                        if (thread.participants ?? []).isEmpty {
                            ContentUnavailableView("Chưa có danh sách thành viên", systemImage: "person.2")
                        }
                    }
                } else {
                    results
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(mode.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Đóng") { dismiss() } }
            .quickLookPreview($preview)
            .task(id: query) { await load() }
        }
    }

    @ViewBuilder
    private var results: some View {
        if mode == .search {
            messageList.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Nhập từ khóa")
        } else {
            messageList
        }
    }

    private var messageList: some View {
        List(messages) { message in
            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty {
                    Text(message.text).textSelection(.enabled)
                }
                ForEach(message.attachments ?? []) { attachment in
                    if attachment.kind == "link", let url = attachment.url, url.scheme == "https" {
                        Link(attachment.title ?? url.host ?? "Mở liên kết", destination: url)
                    } else if ["image", "gif", "sticker", "audio", "video", "file"].contains(attachment.kind) {
                        Button(attachment.filename ?? attachment.title ?? "Mở tệp đính kèm", systemImage: "paperclip") {
                            Task { await open(attachment, in: message) }
                        }
                    }
                }
                if message.timestamp > 0 {
                    Text(Date(timeIntervalSince1970: Double(message.timestamp) / 1000).formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
        }
        .overlay {
            if isLoading { ProgressView() }
            else if let issue, messages.isEmpty {
                ContentUnavailableView(issue, systemImage: "exclamationmark.circle")
            } else if messages.isEmpty {
                ContentUnavailableView(mode == .search && query.isEmpty ? "Nhập từ khóa để tìm tin đã đồng bộ" : "Chưa có kết quả", systemImage: "magnifyingglass")
            }
        }
    }

    private func load() async {
        guard mode != .members else { return }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        messages = []
        issue = nil
        isLoading = false
        guard mode != .search || !term.isEmpty else { return }
        isLoading = true
        defer { if !Task.isCancelled { isLoading = false } }
        do {
            if mode == .search { try await Task.sleep(for: .milliseconds(300)) }
            let method = mode == .search ? "messages.search" : mode == .media ? "messages.media" : "messages.pinned"
            let page: MessagePage = try await core.request(method, params: ["threadID": thread.id, "text": term, "limit": 100])
            try Task.checkCancellation()
            messages = page.messages ?? []
        } catch {
            if !Task.isCancelled { issue = "Không tải được dữ liệu." }
        }
    }

    private func open(_ attachment: Attachment, in message: Message) async {
        do {
            let file: DownloadedFile = try await core.request("media.download", params: ["messageID": message.id, "attachmentID": attachment.id])
            preview = URL(fileURLWithPath: file.path)
        } catch {
            core.issue = "Không mở được tệp đính kèm."
        }
    }
}

struct PollComposer: View {
    @Environment(\.dismiss) private var dismiss
    let create: (String, [String]) async -> Bool
    @State private var question = ""
    @State private var options = ["", ""]
    @State private var working = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Câu hỏi", text: $question)
                Section("Lựa chọn") {
                    ForEach(options.indices, id: \.self) { index in
                        TextField("Lựa chọn \(index + 1)", text: $options[index])
                    }
                    if options.count < 10 {
                        Button("Thêm lựa chọn", systemImage: "plus") { options.append("") }
                    }
                }
                if failed { Text("Messenger chưa tạo được bình chọn.").foregroundStyle(.red) }
            }
            .disabled(working)
            .navigationTitle("Tạo bình chọn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tạo") {
                        working = true
                        Task {
                            if await create(question.trimmingCharacters(in: .whitespacesAndNewlines), cleanOptions) { dismiss() }
                            else { failed = true }
                            working = false
                        }
                    }
                    .disabled(working || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cleanOptions.count < 2)
                }
            }
        }
    }

    private var cleanOptions: [String] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
