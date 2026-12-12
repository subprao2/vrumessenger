import Combine
import Foundation

struct Conversation: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let snippet: String
    let lastActivity: Int64
    let unreadCount: Int
}

struct Message: Decodable, Identifiable {
    let id: String
    let threadID: String
    let isFromMe: Bool
    let text: String
}

struct MessagePage: Decodable {
    let messages: [Message]?
}

struct EmptyReply: Decodable {}

@MainActor
final class MessengerCore: ObservableObject {
    static let shared = MessengerCore()

    @Published private(set) var state = "starting"
    @Published private(set) var inbox: [Conversation] = []
    @Published private(set) var revision = 0
    @Published var issue: String?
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
            if state == "loggedOut" {
                inbox = []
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
        case "message", "historyMessage", "messageRemoved", "pendingResolved":
            revision += 1
        default:
            break
        }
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
        let state: String
        let error: String?
    }

    private enum Failure: Error {
        case request
    }
}
