import Foundation

@main
struct TimelineRegression {
    static func main() {
        let previous = message("previous", at: 10)
        let pending = message("pending:local", at: 20, pending: "pending:local", status: "pending")
        let confirmed = message("confirmed", at: 21, pending: "pending:local")
        var timeline = ConversationTimeline()

        timeline.mergeStored([previous])
        timeline.upsert(pending)
        timeline.mergeStored([])
        precondition(timeline.messages.map(\.id) == ["previous", "pending:local"])

        timeline.upsert(confirmed)
        timeline.mergeStored([previous])
        precondition(timeline.messages.map(\.id) == ["previous", "confirmed"])
        timeline.upsert(pending)
        precondition(timeline.messages.map(\.id) == ["previous", "confirmed"])

        timeline.remove(previous.id)
        timeline.mergeStored([previous])
        precondition(timeline.messages.map(\.id) == ["confirmed"])

        let second = message("pending:second", at: 30, pending: "pending:second", status: "pending")
        timeline.upsert(second)
        timeline.resolve(PendingResolution(threadID: "test", pendingID: second.id, messageID: "second", error: nil))
        precondition(timeline.messages.last?.id == second.id)
        timeline.mergeStored([message("second", at: 31)])
        precondition(timeline.messages.map(\.id) == ["confirmed", "second"])

        let third = message("pending:third", at: 40, status: "pending")
        timeline.resolve(PendingResolution(threadID: "test", pendingID: third.id, messageID: nil, error: "test"))
        timeline.upsert(third)
        precondition(timeline.messages.last?.status == "failed")
        print("Conversation timeline regression checks passed.")
    }

    private static func message(_ id: String, at timestamp: Int64, pending: String? = nil, status: String? = nil) -> Message {
        Message(id: id, threadID: "test", isFromMe: true, text: "test", timestamp: timestamp, isSystem: false,
                isUnsent: false, attachments: nil, reactions: nil, replyTo: nil, status: status, pendingID: pending)
    }
}
