import Foundation

struct Conversation: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let snippet: String
    let lastActivity: Int64
    let unreadCount: Int
    let avatarURL: URL?
    let isMarketplace: Bool
    let isEncrypted: Bool
    let isGroup: Bool
    let pinnedMessageIDs: [String]?
    let participants: [Person]?
    let isMuted: Bool
    let requestList: String?
}

struct Message: Decodable, Identifiable {
    let id: String
    let threadID: String
    let isFromMe: Bool
    let text: String
    let timestamp: Int64
    let isSystem: Bool
    let isUnsent: Bool
    let attachments: [Attachment]?
    let reactions: [Reaction]?
    let replyTo: ReplyQuote?
    var status: String?
    let pendingID: String?
}

struct Person: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let avatarURL: URL?
    let detail: String?
}

struct Attachment: Decodable, Identifiable {
    let id: String
    let kind: String
    let url: URL?
    let previewURL: URL?
    let filename: String?
    let mimeType: String?
    let localPath: String?

    var isImage: Bool {
        if ["image", "gif", "sticker"].contains(kind) || mimeType?.lowercased().hasPrefix("image/") == true { return true }
        guard kind == "file", let filename else { return false }
        let ext = (filename as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif"].contains(ext)
    }
    let title: String?
    let poll: MessengerPoll?
}

struct MessengerPoll: Decodable, Identifiable {
    let id: String
    let question: String?
    let options: [Option]?
    let isComplete: Bool?

    struct Option: Decodable, Identifiable {
        let id: String
        let text: String
        let voteCount: Int
        let voted: Bool?
    }
}

struct DownloadedFile: Decodable {
    let path: String
}

struct Reaction: Decodable {
    let emoji: String
}

struct ReplyQuote: Decodable {
    let text: String
}

struct HistoryStatus: Decodable {
    let ready: Bool
}


struct MessagePage: Decodable {
    let messages: [Message]?
    let hasMore: Bool?
}

struct EmptyReply: Decodable {}
