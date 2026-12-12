import Foundation

enum ConversationEvent {
    case message(Message)
    case removed(MessageRemoval)
    case resolved(PendingResolution)
    case history(HistoryActivity)
}

struct MessageRemoval: Decodable {
    let threadID: String
    let messageID: String
}

struct PendingResolution: Decodable {
    let threadID: String
    let pendingID: String
    let messageID: String?
    let error: String?
}

struct HistoryActivity: Decodable {
    let threadID: String
    let running: Bool
    let error: String?
}

struct ConversationTimeline {
    private(set) var messages: [Message] = []
    private var removedIDs: Set<String> = []
    private var replacements: [String: String] = [:]
    private var failedIDs: Set<String> = []

    mutating func mergeStored(_ stored: [Message]) {
        let knownIDs = Set(messages.map(\.id))
        for message in stored where !knownIDs.contains(message.id) {
            store(message)
        }
        sort()
    }

    mutating func upsert(_ message: Message) {
        store(message)
        sort()
    }

    mutating func remove(_ id: String) {
        removedIDs.insert(id)
        messages.removeAll { $0.id == id }
    }

    mutating func resolve(_ resolution: PendingResolution) {
        if resolution.error?.isEmpty == false {
            failedIDs.insert(resolution.pendingID)
            if let index = messages.firstIndex(where: { $0.id == resolution.pendingID }) {
                messages[index].status = "failed"
            }
        } else if let messageID = resolution.messageID, !messageID.isEmpty {
            replacements[messageID] = resolution.pendingID
            if messages.contains(where: { $0.id == messageID }) {
                remove(resolution.pendingID)
            }
        }
    }

    private mutating func store(_ input: Message) {
        guard !removedIDs.contains(input.id) else { return }
        var message = input
        if failedIDs.contains(message.id) {
            message.status = "failed"
        }
        if let pendingID = message.pendingID ?? replacements[message.id], pendingID != message.id {
            remove(pendingID)
        }
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
        } else {
            messages.append(message)
        }
    }

    private mutating func sort() {
        messages.sort {
            $0.timestamp == $1.timestamp ? $0.id < $1.id : $0.timestamp < $1.timestamp
        }
    }
}
