import SwiftUI

struct InboxView: View {
    @ObservedObject var core: MessengerCore
    @State private var query = ""
    @State private var filter: InboxFilter = .all
    @State private var path: Conversation?
    @State private var showPeople = false
    @State private var confirmSignOut = false
    @State private var loadingMore = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(InboxFilter.allCases) { item in
                        Button {
                            filter = item
                        } label: {
                            Label(item.rawValue, systemImage: item.icon)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .foregroundStyle(filter == item ? Color.white : Color.primary)
                                .background(filter == item ? Color.teal : Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == item ? [.isSelected] : [])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)

            List {
                ForEach(visibleThreads) { thread in
                    Button {
                        path = thread
                    } label: {
                        InboxRow(thread: thread)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .swipeActions {
                        if thread.unreadCount > 0 {
                            Button("Đã đọc", systemImage: "envelope.open") {
                                Task {
                                    let _: EmptyReply? = try? await core.request("threads.markRead", params: ["threadID": thread.id])
                                }
                            }
                            .tint(.teal)
                        }
                    }
                }
                if !visibleThreads.isEmpty, query.isEmpty, filter == .all {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        if loadingMore { ProgressView() }
                        else { Text("Tải thêm cuộc trò chuyện") }
                    }
                    .disabled(loadingMore)
                }
            }
            .listStyle(.plain)
            .refreshable { await core.refreshInbox() }
            .overlay {
                if visibleThreads.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "Chưa có hội thoại" : "Không tìm thấy hội thoại",
                                           systemImage: "bubble.left.and.bubble.right")
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tìm trong hộp thư")
        .navigationDestination(item: $path) { thread in
            ConversationView(thread: thread, core: core)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Tin nhắn mới", systemImage: "square.and.pencil") { showPeople = true }
            }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("Cập nhật hộp thư", systemImage: "arrow.clockwise") {
                        Task { await core.refreshInbox() }
                    }
                    Button("Đăng xuất", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        confirmSignOut = true
                    }
                } label: {
                    Label("Tài khoản", systemImage: "person.crop.circle")
                }
            }
        }
        .confirmationDialog("Đăng xuất khỏi VRUMessenger?", isPresented: $confirmSignOut) {
            Button("Đăng xuất", role: .destructive) {
                Task {
                    do { let _: EmptyReply = try await core.request("logout") }
                    catch { core.issue = "Không thể đăng xuất. Hãy thử lại." }
                }
            }
        }
        .sheet(isPresented: $showPeople) {
            PeopleSearch(core: core) { thread in
                showPeople = false
                path = thread
            }
        }
    }

    private var visibleThreads: [Conversation] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return core.inbox.filter { thread in
            filter.includes(thread) && (term.isEmpty || thread.name.localizedStandardContains(term) || thread.snippet.localizedStandardContains(term))
        }.sorted {
            $0.lastActivity == $1.lastActivity ? $0.id < $1.id : $0.lastActivity > $1.lastActivity
        }
    }

    private func loadMore() async {
        loadingMore = true
        defer { loadingMore = false }
        do {
            let _: EmptyReply = try await core.request("threads.loadMore")
        } catch {
            core.issue = "Không tải thêm được hội thoại."
        }
    }
}

private enum InboxFilter: String, CaseIterable, Identifiable {
    case all = "Tất cả"
    case unread = "Chưa đọc"
    case marketplace = "Marketplace"
    case requests = "Tin nhắn chờ"

    var id: Self { self }
    var icon: String {
        switch self {
        case .all: "tray"
        case .unread: "envelope.badge"
        case .marketplace: "storefront"
        case .requests: "tray.and.arrow.down"
        }
    }

    func includes(_ thread: Conversation) -> Bool {
        let isRequest = !(thread.requestList ?? "").isEmpty
        switch self {
        case .all: return !isRequest
        case .unread: return !isRequest && thread.unreadCount > 0
        case .marketplace: return !isRequest && thread.isMarketplace
        case .requests: return isRequest
        }
    }
}

struct MessengerAvatar: View {
    let name: String
    let url: URL?
    var size: CGFloat = 50

    var body: some View {
        AsyncImage(url: url.flatMap { $0.scheme == "https" ? $0 : nil }) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Circle().fill(.teal.opacity(0.13))
                    .overlay {
                        Text(String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased())
                            .font(.system(size: size * 0.28, weight: .semibold))
                            .foregroundStyle(.teal)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

private struct InboxRow: View {
    let thread: Conversation

    var body: some View {
        HStack(spacing: 12) {
            MessengerAvatar(name: thread.name, url: thread.avatarURL)
            VStack(alignment: .leading, spacing: 5) {
                Text(thread.name)
                    .font(.body.weight(thread.unreadCount > 0 ? .bold : .semibold))
                    .lineLimit(1)
                if !thread.snippet.isEmpty {
                    Text(thread.snippet)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) {
                if thread.lastActivity > 0 {
                    let date = Date(timeIntervalSince1970: Double(thread.lastActivity) / 1000)
                    Text(Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if thread.unreadCount > 0 {
                    Text(thread.unreadCount > 99 ? "99+" : String(thread.unreadCount))
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .foregroundStyle(.white)
                        .background(.teal, in: Capsule())
                        .accessibilityLabel("\(thread.unreadCount) tin chưa đọc")
                }
            }
        }
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}

private struct PeopleSearch: View {
    @Environment(\.dismiss) private var dismiss
    let core: MessengerCore
    let select: (Conversation) -> Void
    @State private var query = ""
    @State private var people: [Person] = []
    @State private var searching = false
    @State private var opening = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List(people) { person in
                Button {
                    Task {
                        opening = true
                        defer { opening = false }
                        do { select(try await core.request("threads.open", params: ["userID": person.id])) }
                        catch { issue = "Không mở được hội thoại." }
                    }
                } label: {
                    HStack(spacing: 12) {
                        MessengerAvatar(name: person.name, url: person.avatarURL, size: 42)
                        VStack(alignment: .leading) {
                            Text(person.name)
                            if let detail = person.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .disabled(opening)
            }
            .listStyle(.plain)
            .overlay {
                if searching || opening {
                    ProgressView()
                } else if let issue {
                    ContentUnavailableView(issue, systemImage: "exclamationmark.circle")
                } else if people.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "Nhập tên người nhận" : "Không tìm thấy người nhận", systemImage: "person.crop.circle")
                }
            }
            .navigationTitle("Tin nhắn mới")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tìm người trên Messenger")
            .toolbar { Button("Đóng") { dismiss() } }
            .task(id: query) { await search() }
        }
    }

    private func search() async {
        people = []
        issue = nil
        searching = false
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        searching = true
        defer { if !Task.isCancelled { searching = false } }
        do {
            try await Task.sleep(for: .milliseconds(350))
            let found: [Person] = try await core.request("contacts.searchPeople", params: ["text": term])
            try Task.checkCancellation()
            people = found
        } catch {
            if !Task.isCancelled { issue = "Chưa tìm được người nhận." }
        }
    }
}
