// Run against the real delivery code without a signed app or a live push.
// See PushServer/README.md for the standalone macOS test command.
import Foundation
import UserNotifications

@main
struct NotificationFilterTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let filter = NotificationFilter(directory: directory)
        let now = Int64(Date.now.timeIntervalSince1970 * 1000)
        let rooms = ["archived": -1, "muted": now + 60_000, "expired": now - 1]
        try filter.saveRooms(JSONEncoder().encode(rooms))

        let json = #"{"preview":{"title":"Sender","body":"Text","senderID":"@a","senderName":"A","isGroup":false},"mentionsMe":true}"#
        let mention = try JSONDecoder().decode(NotificationDecision.self, from: Data(json.utf8))
        let thread = try JSONDecoder().decode(NotificationDecision.self, from: Data(#"{"followedThread":true,"threadRootID":"$root"}"#.utf8))
        let missingKey = try JSONDecoder().decode(NotificationDecision.self, from: Data(#"{"mentionsMe":true}"#.utf8))

        func check(_ room: String, suppressed: Bool, flags: [String: Bool] = [:],
                   decision: NotificationDecision? = nil, beforeFinish: () throws -> Void = {}) throws {
            let delivery = NotificationDelivery(filter: filter)
            let content = UNMutableNotificationContent()
            content.title = "Fallback"
            content.sound = .default
            content.badge = 1
            content.userInfo = flags
            content.userInfo["chatID"] = room
            content.userInfo["messageID"] = "event"
            var count = 0
            delivery.begin(content: content) { result in
                count += 1
                precondition(result.title.isEmpty == suppressed, "Unexpected decision in \(room)")
                if suppressed {
                    precondition(result.badge == nil && result.sound == nil && result.body.isEmpty && result.userInfo.isEmpty)
                }
            }
            if let decision { _ = delivery.prepare(decision) }
            try beforeFinish()
            delivery.finish()
            delivery.finish(content: content)
            precondition(count == 1)
        }

        try check("archived", suppressed: true)
        try check("muted", suppressed: true, flags: ["highlight": true])
        try check("expired", suppressed: false)
        try check("muted", suppressed: false, flags: ["isFollowedThread": true])
        try check("muted", suppressed: false, flags: ["isMention": true])
        try check("muted", suppressed: false, decision: mention)
        try check("muted", suppressed: false, decision: missingKey)
        try check("archived", suppressed: false, decision: thread)
        try check("open", suppressed: true, decision: mention) { try filter.saveSeen(["event": now + 60_000]) }
        try check("muted", suppressed: true, flags: ["isFollowedThread": true])
        try check("archived", suppressed: true, decision: thread)
        precondition(!filter.hasSeen(["messageID": "event", "originalEventID": "reaction"]))
        try filter.saveSeen(["event": now - 1])
        try check("open", suppressed: false)
        try check("open", suppressed: true) { try filter.saveRooms(Data(#"{"open":-1}"#.utf8)) }
        filter.clear()
        try check("open", suppressed: false)
        print("Notification filter tests passed")
    }
}
