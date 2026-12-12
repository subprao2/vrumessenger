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

    @Published private(set) var state = "starting"
    @Published private(set) var accountID: String?
    @Published private(set) var inbox: [Conversation] = []
    let messageEvents = PassthroughSubject<ConversationEvent, Never>()
    @Published var issue: String?
    @Published var roomDeliveries: [String: RoomDelivery] = [:]
    private var sequence = 0
    private var replies: [Int: (Data) -> Void] = [:]
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        do {
            var directory = URL.applicationSupportDirectory.appending(path: "VRUMessenger", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            directory.path.withCString { path in
                MMStart(UnsafeMutablePointer(mutating: path)) { raw in
                    guard let raw else { return }
                    let data = Data(String(cString: raw).utf8)
                    Task { @MainActor in MessengerCore.shared.receive(data) }
                }
            }
        } catch {
            issue = "Không tạo được kho lưu trữ trên thiết bị."
        }
    }

    func request<T: Decodable>(_ method: String, params: [String: Any] = [:]) async throws -> T {
        sequence += 1
        let id = sequence
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        return try await withCheckedThrowingContinuation { continuation in
            replies[id] = { data in
                do {
                    let reply = try JSONDecoder().decode(Reply<T>.self, from: data)
                    guard let result = reply.result else {
                        throw Failure.request
                    }
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            String(decoding: data, as: UTF8.self).withCString { MMRequest(UnsafeMutablePointer(mutating: $0)) }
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
            state = status.state
            accountID = state == "loggedOut" ? nil : status.account?.id ?? accountID
            if state == "loggedOut" {
                inbox = []
                roomDeliveries = [:]
            }
            if status.error?.isEmpty == false {
                issue = "Không thể kết nối Messenger. Hãy kiểm tra phiên Facebook rồi thử lại."
            }
            if state == "connected" {
                Task {
                    if let threads: [Conversation] = try? await request("threads.list"), state != "loggedOut" {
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

    func action(_ method: String, params: [String: Any] = [:]) async throws {
        let _: EmptyReply = try await request(method, params: params)
    }

    func refreshInbox() async {
        do {
            let _: EmptyReply = try await request("threads.refresh")
            let threads: [Conversation] = try await request("threads.list")
            if state != "loggedOut" { inbox = threads }
        } catch {
            issue = "Chưa cập nhật được hộp thư."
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
        struct Account: Decodable { let id: String }
        let account: Account?
        let state: String
        let error: String?
    }

    private enum Failure: Error {
        case request
    }
}
