import SwiftUI

struct InboxView: View {
    @ObservedObject var core: MessengerCore
    let showAccounts: () -> Void
    @State private var query = ""
    @State private var filter: InboxFilter = .all
    @State private var path: InboxConversation?
    @State private var showPeople = false
    @State private var confirmSignOut = false
    @State private var loadingMore = false
    @State private var requestList = "mayKnow"

    private var activeAccountName: String {
        if core.allAccounts { return "Tất cả tài khoản" }
        return core.profiles.first(where: { $0.id == core.profileID })?.name ?? "Tài khoản Facebook"
    }

    var body: some View {
        VStack(spacing: 0) {
            if core.allAccounts {
                let offline = accounts.filter { $0.state != "connected" }.count
                if offline > 0 {
                    Text("\(offline) tài khoản chưa kết nối")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            } else if core.state == "connecting" || core.state == "disconnected" {
                HStack(spacing: 8) {
                    if core.state == "disconnected" {
                        Image(systemName: "exclamationmark.circle")
                        Text("Mất kết nối Messenger")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Đang kết nối Messenger")
                    }
                }
                .accessibilityElement(children: .combine)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .secondarySystemBackground))
            }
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
                                .background(filter == item ? Color.vruBlue : Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == item ? [.isSelected] : [])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)

            if filter == .requests {
                Picker("Danh sách tin nhắn chờ", selection: $requestList) {
                    Text("Có thể quen").tag("mayKnow")
                    Text("Spam").tag("spam")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            List {
                ForEach(visibleThreads) { row in
                    let thread = row.thread
                    if let account = account(for: row.profileID) {
                        let generation = account.generation
                        Button {
                            path = row
                        } label: {
                            InboxRow(thread: thread, note: account.customerNotes[thread.id],
                                     accountName: core.allAccounts ? core.profiles.first { $0.id == row.profileID }?.name : nil)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .swipeActions {
                            if thread.unreadCount > 0 {
                                Button("Đã đọc", systemImage: "envelope.open") {
                                    Task {
                                        let _: EmptyReply? = try? await account.request("threads.markRead", params: ["threadID": thread.id], expectedGeneration: generation)
                                    }
                                }
                                .tint(.vruBlue)
                            } else if filter != .requests {
                                Button("Chưa đọc", systemImage: "envelope.badge") {
                                    Task {
                                        do { try await account.action("threads.setUnread", params: ["threadID": thread.id, "enabled": true], expectedGeneration: generation) }
                                        catch { core.issue = "Chưa đánh dấu được hội thoại." }
                                    }
                                }
                                .tint(.vruBlue)
                            }
                        }
                    }
                }
                if query.isEmpty && (filter == .requests || (filter == .all && !visibleThreads.isEmpty)) {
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
            .refreshable {
                if filter == .requests { await fetchRequests() }
                else { await refreshInboxes() }
            }
            .overlay {
                if visibleThreads.isEmpty, filter != .requests {
                    ContentUnavailableView(query.isEmpty ? "Chưa có hội thoại" : "Không tìm thấy hội thoại",
                                           systemImage: "bubble.left.and.bubble.right")
                }
            }
        }
        .task(id: filter == .requests ? [requestList] + accounts.filter { $0.state == "connected" }.map { String($0.generation) }.sorted() : []) {
            if filter == .requests { await fetchRequests() }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tìm trong hộp thư")
        .navigationDestination(item: $path) { row in
            if let account = account(for: row.profileID) {
                ConversationView(thread: row.thread, core: account, sessionGeneration: account.generation)
                    .onReceive(account.$issue) { issue in
                        if account !== core, let issue {
                            core.issue = issue
                            account.issue = nil
                        }
                    }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Menu {
                    Button {
                        core.setAllAccounts(true)
                    } label: {
                        Label("Tất cả tài khoản", systemImage: core.allAccounts ? "checkmark" : "tray.2")
                    }
                    ForEach(core.profiles) { profile in
                        Button {
                            core.setAllAccounts(false)
                            guard profile.id != core.profileID else { return }
                            core.activate(profile.id)
                        } label: {
                            if !core.allAccounts && profile.id == core.profileID {
                                Label(profile.name, systemImage: "checkmark")
                            } else {
                                Text(profile.name)
                            }
                        }
                    }
                    Divider()
                    Button("Quản lý tài khoản và proxy", systemImage: "person.2") { showAccounts() }
                } label: {
                    VStack(spacing: 2) {
                        Text("Hộp thư")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        HStack(spacing: 4) {
                            Text(activeAccountName)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.vruBlue)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Đổi tài khoản")
                .accessibilityValue(activeAccountName)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Tin nhắn mới", systemImage: "square.and.pencil") { showPeople = true }
                    .disabled(core.state != "connected")
            }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("Cập nhật hộp thư", systemImage: "arrow.clockwise") {
                        Task { await refreshInboxes() }
                    }
                    if !core.allAccounts {
                        Button("Đăng xuất", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            confirmSignOut = true
                        }
                    }
                } label: {
                    Label("Tùy chọn hộp thư", systemImage: "ellipsis.circle")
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
                if let id = core.profileID { path = InboxConversation(profileID: id, thread: thread) }
            }
        }
    }

    private var accounts: [MessengerCore] {
        core.allAccounts ? [core] + Array(core.additionalAccounts.values) : [core]
    }

    private func account(for profileID: UUID) -> MessengerCore? {
        if core.profileID == profileID { return core }
        return core.additionalAccounts[profileID]
    }

    private func refreshInboxes() async {
        for account in accounts where account.state == "connected" {
            await account.refreshInbox()
        }
    }

    private var visibleThreads: [InboxConversation] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return accounts.flatMap { account -> [InboxConversation] in
            guard let id = account.profileID else { return [] }
            return account.inbox.compactMap { thread in
                guard filter.includes(thread), filter != .requests || thread.requestList == requestList else { return nil }
                let note = account.customerNotes[thread.id]
                guard term.isEmpty || thread.name.localizedStandardContains(term) || thread.snippet.localizedStandardContains(term)
                    || note?.text.localizedStandardContains(term) == true
                    || note?.tags.contains(where: { $0.localizedStandardContains(term) }) == true else { return nil }
                return InboxConversation(profileID: id, thread: thread)
            }
        }.sorted {
            if $0.thread.lastActivity != $1.thread.lastActivity { return $0.thread.lastActivity > $1.thread.lastActivity }
            return $0.id < $1.id
        }
    }

    private func fetchRequests() async {
        await loadAcrossAccounts("requests.load", params: ["requestList": requestList])
    }

    private func loadMore() async {
        loadingMore = true
        defer { loadingMore = false }
        if filter == .requests {
            await loadAcrossAccounts("requests.load", params: ["requestList": requestList, "more": true])
        } else {
            await loadAcrossAccounts("threads.loadMore", params: [:])
        }
    }

    private func loadAcrossAccounts(_ method: String, params: [String: Any]) async {
        for account in accounts where !core.allAccounts || account.state == "connected" {
            guard !Task.isCancelled else { return }
            do { try await account.action(method, params: params) }
            catch { if !Task.isCancelled { core.issue = "Không tải thêm được hội thoại." } }
        }
    }
}

private struct InboxConversation: Identifiable, Hashable {
    let profileID: UUID
    let thread: Conversation
    var id: String { profileID.uuidString + ":" + thread.id }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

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
                Circle().fill(Color.vruBlue.opacity(0.13))
                    .overlay {
                        Text(String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased())
                            .font(.system(size: size * 0.28, weight: .semibold))
                            .foregroundStyle(Color.vruBlue)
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
    let note: CustomerNote?
    let accountName: String?

    private var pinCount: Int { thread.pinnedMessageIDs?.count ?? 0 }

    var body: some View {
        HStack(spacing: 12) {
            MessengerAvatar(name: thread.name, url: thread.avatarURL)
            VStack(alignment: .leading, spacing: 5) {
                Text(thread.name)
                    .font(.body.weight(thread.unreadCount > 0 ? .bold : .semibold))
                    .lineLimit(1)
                if let accountName {
                    Label(accountName, systemImage: "person.crop.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.vruBlue)
                        .lineLimit(1)
                }
                if !thread.snippet.isEmpty {
                    Text(thread.snippet)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if pinCount > 0 {
                    Label("Đã ghim · \(pinCount)", systemImage: "pin.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.vruBlue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.vruBlue.opacity(0.12), in: Capsule())
                }
                if let note, !note.text.isEmpty {
                    Label {
                        Text(note.text)
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: "note.text")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Ghi chú: \(note.text)")
                }
                if let note, !note.tags.isEmpty {
                    Label(note.tags.joined(separator: " · "), systemImage: "tag")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.vruBlue)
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
                        .background(Color.vruBlue, in: Capsule())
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
    @State private var selection: [Person] = []
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List {
                if !selection.isEmpty {
                    Section("Người nhận") {
                        ForEach(selection) { person in
                            Button(role: .destructive) {
                                selection.removeAll { $0.id == person.id }
                            } label: {
                                Label(person.name, systemImage: "minus.circle")
                            }
                        }
                    }
                }
                ForEach(people) { person in
                    Button {
                        if selection.contains(where: { $0.id == person.id }) {
                            selection.removeAll { $0.id == person.id }
                        } else {
                            selection.append(person)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            MessengerAvatar(name: person.name, url: person.avatarURL, size: 42)
                            VStack(alignment: .leading) {
                                Text(person.name)
                                if let detail = person.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if selection.contains(where: { $0.id == person.id }) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.vruBlue)
                            }
                        }
                    }
                    .disabled(opening)
                }
            }
            .listStyle(.plain)
            .overlay {
                if searching || opening {
                    ProgressView()
                } else if let issue {
                    ContentUnavailableView(issue, systemImage: "exclamationmark.circle")
                } else if people.isEmpty && selection.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "Nhập tên người nhận" : "Không tìm thấy người nhận", systemImage: "person.crop.circle")
                }
            }
            .navigationTitle("Tin nhắn mới")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tìm người trên Messenger")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selection.count > 1 ? "Tạo nhóm" : "Mở chat") { Task { await openSelection() } }
                        .disabled(selection.isEmpty || opening)
                }
            }
            .task(id: query) { await search() }
        }
    }

    private func openSelection() async {
        guard let first = selection.first else { return }
        opening = true
        issue = nil
        defer { opening = false }
        do {
            if selection.count == 1 {
                select(try await core.request("threads.open", params: ["userID": first.id]))
            } else {
                select(try await core.request("threads.createGroup", params: ["userIDs": selection.map(\.id)]))
            }
        } catch {
            issue = "Không mở được hội thoại."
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
