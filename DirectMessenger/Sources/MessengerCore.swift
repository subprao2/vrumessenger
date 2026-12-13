import Combine
import Foundation

enum RoomDelivery {
    case active(String)
    case failed(message: String, recoverableText: String)

    var isActive: Bool {
        if case .active = self { return true }
        return false
    }
}

@MainActor
final class MessengerCore: ObservableObject {
    static let shared = MessengerCore()
    private static var nextGeneration: Int64 = 0
    private static var running: [Int64: MessengerCore] = [:]

    @Published private(set) var allAccounts = false
    private(set) var additionalAccounts: [UUID: MessengerCore] = [:]
    private var accountObservers: [UUID: AnyCancellable] = [:]
    private let secondary: Bool

    func setAllAccounts(_ enabled: Bool) {
        guard enabled != allAccounts else { return }
        allAccounts = enabled
        reconcileAccounts()
    }

    private func reconcileAccounts() {
        let desired = allAccounts ? profiles.filter { $0.id != profileID && $0.facebookID != nil } : []
        let ids = Set(desired.map(\.id))
        for id in Array(additionalAccounts.keys) where !ids.contains(id) {
            removeAdditionalAccount(id)
        }
        for profile in desired where additionalAccounts[profile.id] == nil {
            let account = MessengerCore(secondary: true)
            account.profiles = [profile]
            additionalAccounts[profile.id] = account
            accountObservers[profile.id] = account.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            account.activate(profile.id)
        }
    }

    private func removeAdditionalAccount(_ id: UUID) {
        accountObservers.removeValue(forKey: id)
        additionalAccounts.removeValue(forKey: id)?.stopSession()
    }

    private func stopSession() {
        Self.running.removeValue(forKey: generation)
        MMStop(generation)
        generation = 0
        let previous = replies
        replies.removeAll()
        previous.values.forEach { $0(nil) }
    }

    @Published private(set) var state = "starting"
    @Published private(set) var accountID: String?
    @Published private(set) var inbox: [Conversation] = []
    let messageEvents = PassthroughSubject<ConversationEvent, Never>()
    @Published var issue: String?
    @Published var roomDeliveries: [String: RoomDelivery] = [:]
    @Published private(set) var profiles: [MessengerProfile] = []
    @Published private(set) var profileID: UUID?
    @Published private(set) var customerNotes: [String: CustomerNote] = [:]
    private var customerNotesURL: URL?
    private var sequence = 0
    private(set) var generation: Int64 = 0
    private var replies: [Int: (Data?) -> Void] = [:]

    private init(secondary: Bool = false) { self.secondary = secondary }

    func start() {
        guard profileID == nil else { return }
        if let saved = UserDefaults.standard.data(forKey: "messenger.profiles"),
           let decoded = try? JSONDecoder().decode([MessengerProfile].self, from: saved) {
            profiles = decoded
        }
        if profiles.isEmpty {
            profiles = [.init(id: UUID(), name: "Tài khoản Facebook", legacy: true)]
        }
        let saved = UserDefaults.standard.string(forKey: "messenger.activeProfile")
        if let active = profiles.first(where: { $0.id.uuidString == saved }) ?? profiles.first {
            activate(active.id)
        }
    }

    func activate(_ id: UUID, resumeSession: Bool = true) {
        guard let profile = profiles.first(where: { $0.id == id }) else { return }
        do {
            let base = URL.applicationSupportDirectory.appending(path: "VRUMessenger", directoryHint: .isDirectory)
            var directory = profile.legacy ? base : base.appending(path: "Accounts").appending(path: id.uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let savedProxy = MessengerProxy.read(id)
            guard profile.proxyEnabled != true || savedProxy != nil else {
                if profileID == nil { state = "loggedOut" }
                issue = "Không đọc được proxy của tài khoản từ Keychain."
                return
            }
            let proxy = savedProxy?.url.absoluteString ?? ""
            if !secondary { removeAdditionalAccount(id) }
            stopSession()
            Self.nextGeneration += 1
            generation = Self.nextGeneration
            let next = generation
            Self.running[next] = self
            let notesURL = directory.appending(path: "customer-notes.json")
            customerNotes = (try? Data(contentsOf: notesURL))
                .flatMap { try? JSONDecoder().decode([String: CustomerNote].self, from: $0) } ?? [:]
            customerNotesURL = notesURL
            profileID = id
            state = "starting"
            accountID = nil
            inbox = []
            roomDeliveries = [:]
            issue = nil
            saveProfiles()
            directory.path.withCString { path in
                proxy.withCString { address in
                    MMStart(UnsafeMutablePointer(mutating: path), UnsafeMutablePointer(mutating: address), next, resumeSession ? 1 : 0) { generation, raw in
                        guard let raw else { return }
                        let data = Data(String(cString: raw).utf8)
                        Task { @MainActor in
                            MessengerCore.running[generation]?.receive(data)
                        }
                    }
                }
            }
            if !secondary { reconcileAccounts() }
        } catch {
            if profileID == nil { state = "loggedOut" }
            issue = "Không tạo được kho lưu trữ cho tài khoản này."
        }
    }

    func updateProxy(_ proxy: MessengerProxy?, for id: UUID) -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == id }),
              MessengerProxy.save(proxy, for: id) else { return false }
        profiles[index].proxyEnabled = proxy != nil
        saveProfiles()
        if profileID == id { activate(id) }
        else if allAccounts {
            removeAdditionalAccount(id)
            reconcileAccounts()
        }
        return true
    }

    func login(_ cookies: [String: String], proxy: MessengerProxy?, adding: Bool) async {
        guard let user = cookies["c_user"] else { return }
        var profile = profiles.first { $0.facebookID == user }
            ?? profiles.first { !adding && $0.id == profileID && $0.facebookID == nil }
            ?? MessengerProfile(id: UUID(), facebookID: user, name: "Facebook \(user)")
        if adding || profileID != profile.id {
            guard MessengerProxy.save(proxy, for: profile.id) else {
                issue = "Không lưu được proxy vào Keychain."
                return
            }
            profile.proxyEnabled = proxy != nil
        }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        if profileID != profile.id || adding {
            let previous = generation
            activate(profile.id, resumeSession: false)
            guard generation != previous, profileID == profile.id else { return }
        }
        let target = generation
        do {
            try await action("login", params: ["cookies": cookies])
        } catch {
            if generation == target { issue = "Phiên đăng nhập Facebook chưa được Messenger chấp nhận." }
        }
    }

    func saveCustomerNote(_ note: CustomerNote, threadID: String, expectedGeneration: Int64) throws {
        guard generation == expectedGeneration, let customerNotesURL else { throw Failure.request }
        var updated = customerNotes
        updated[threadID] = note.text.isEmpty && note.tags.isEmpty ? nil : note
        let data = try JSONEncoder().encode(updated)
        try data.write(to: customerNotesURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        customerNotes = updated
    }

    func currentProxy() -> MessengerProxy? {
        profileID.flatMap { MessengerProxy.read($0) }
    }

    private func saveProfiles() {
        guard !secondary else { return }
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: "messenger.profiles") }
        UserDefaults.standard.set(profileID?.uuidString, forKey: "messenger.activeProfile")
    }

    func request<T: Decodable>(_ method: String, params: [String: Any] = [:], expectedGeneration: Int64? = nil) async throws -> T {
        guard expectedGeneration == nil || expectedGeneration == generation else { throw Failure.request }
        sequence += 1
        let id = sequence
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        return try await withCheckedThrowingContinuation { continuation in
            replies[id] = { data in
                do {
                    guard let data else { throw Failure.request }
                    let reply = try JSONDecoder().decode(Reply<T>.self, from: data)
                    guard let result = reply.result else { throw Failure.request }
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            let accepted = String(decoding: data, as: UTF8.self).withCString {
                MMRequest(generation, UnsafeMutablePointer(mutating: $0))
            }
            if accepted == 0 { replies.removeValue(forKey: id)?(nil) }
        }
    }

    private func receive(_ data: Data) {
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { return }
        if let id = header.id {
            replies.removeValue(forKey: id)?(data)
            return
        }
        switch header.event {
        case "state":
            guard let status = try? JSONDecoder().decode(Event<Status>.self, from: data).data else { return }
            let previousState = state
            state = status.state
            accountID = state == "loggedOut" ? nil : status.account?.id ?? accountID
            if state != "loggedOut", let account = status.account,
               let index = profiles.firstIndex(where: { $0.id == profileID }),
               profiles[index].facebookID != account.id || profiles[index].name != account.name {
                profiles[index].facebookID = account.id
                profiles[index].name = account.name
                saveProfiles()
                if !secondary { reconcileAccounts() }
            }
            if state == "loggedOut" {
                inbox = []
                roomDeliveries = [:]
            }
            if state == "loggedOut", status.error?.isEmpty == false {
                issue = "Không thể kết nối Messenger. Hãy kiểm tra phiên Facebook rồi thử lại."
            }
            if state == "connected" || ((state == "connecting" || state == "disconnected") && previousState == "starting") {
                let connection = generation
                let wasConnected = state == "connected"
                Task {
                    if let threads: [Conversation] = try? await request("threads.list", expectedGeneration: connection),
                       connection == generation, state != "loggedOut", wasConnected || state != "connected" {
                        inbox = threads
                    }
                }
            }
        case "thread":
            guard state != "loggedOut",
                  let thread = try? JSONDecoder().decode(Event<Conversation>.self, from: data).data else { return }
            inbox.removeAll { $0.id == thread.id }
            inbox.append(thread)
        case "threadRemoved":
            if let removed = try? JSONDecoder().decode(Event<RemovedThread>.self, from: data).data {
                inbox.removeAll { $0.id == removed.threadID }
            }
        case "message", "historyMessage":
            if let message = try? JSONDecoder().decode(Event<Message>.self, from: data).data {
                messageEvents.send(.message(message))
            }
        case "messageRemoved":
            if let removal = try? JSONDecoder().decode(Event<MessageRemoval>.self, from: data).data {
                messageEvents.send(.removed(removal))
            }
        case "pendingResolved":
            if let resolution = try? JSONDecoder().decode(Event<PendingResolution>.self, from: data).data {
                messageEvents.send(.resolved(resolution))
            }
        case "historyActivity":
            if let activity = try? JSONDecoder().decode(Event<HistoryActivity>.self, from: data).data {
                messageEvents.send(.history(activity))
            }
        default:
            break
        }
    }

    func action(_ method: String, params: [String: Any] = [:], expectedGeneration: Int64? = nil) async throws {
        let _: EmptyReply = try await request(method, params: params, expectedGeneration: expectedGeneration)
    }

    func setAppActive(_ active: Bool) async {
        for account in [self] + Array(additionalAccounts.values) {
            try? await account.action("app.setActive", params: ["enabled": active])
        }
    }

    func refreshInbox() async {
        let connection = generation
        do {
            let _: EmptyReply = try await request("threads.refresh")
            let threads: [Conversation] = try await request("threads.list")
            if connection == generation && state != "loggedOut" { inbox = threads }
        } catch {
            if connection == generation { issue = "Chưa cập nhật được hộp thư." }
        }
    }

    private struct RemovedThread: Decodable {
        let threadID: String
    }

    private struct Header: Decodable {
        let id: Int?
        let event: String?
    }

    private struct Reply<T: Decodable>: Decodable {
        let result: T?
    }

    private struct Event<T: Decodable>: Decodable {
        let data: T
    }

    private struct Status: Decodable {
        struct Account: Decodable { let id: String; let name: String }
        let account: Account?
        let state: String
        let error: String?
    }

    private enum Failure: Error {
        case request
    }
}
