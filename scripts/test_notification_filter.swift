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
        try Data(#"{"old":"mxc://test/slack"}"#.utf8).write(to: directory.appending(path: "notifications-icons.json"))
        precondition(filter.artwork(for: "old")?.icon == "mxc://test/slack")
        let now = Int64(Date.now.timeIntervalSince1970 * 1000)
        let rooms = ["archived": -1, "muted": now + 60_000, "expired": now - 1]
        try filter.saveRooms(JSONSerialization.data(withJSONObject: [
            "rooms": rooms, "artwork": [
                "a": ["icon": "mxc://test/A", "slackWorkspace": "Orbit"],
                "b": ["discordServer": "orbit-club"]
            ]
        ]))
        precondition(filter.artwork(for: "a")?.icon == "mxc://test/A")
        precondition(filter.artwork(for: "a")?.slackWorkspace == "Orbit")
        precondition(filter.artwork(for: "b")?.discordServer == "orbit-club")
        precondition(filter.artwork(for: "open") == nil)

        precondition(DiscordMonogram.initials("orbit-club") == "OC")
        precondition(DiscordMonogram.initials("  North Star Team") == "NS")
        precondition(DiscordMonogram.initials("Café") == "C")
        precondition(DiscordMonogram.png("orbit-club") != nil)

        let json = #"{"preview":{"title":"Sender","body":"Text","senderID":"@a","senderName":"A","isGroup":false},"mentionsMe":true}"#
        let mention = try JSONDecoder().decode(NotificationDecision.self, from: Data(json.utf8))
        let thread = try JSONDecoder().decode(NotificationDecision.self, from: Data(#"{"followedThread":true,"threadRootID":"$root"}"#.utf8))
        let missingKey = try JSONDecoder().decode(NotificationDecision.self, from: Data(#"{"mentionsMe":true}"#.utf8))

        let reactionJSON = ##"{"preview":{"title":"#launch","senderName":"Alice","senderID":"@a","isGroup":true,"body":"Reacted ❤️ to “Ready”","targetEventID":"$original"}}"##
        let reaction = try JSONDecoder().decode(NotificationDecision.self, from: Data(reactionJSON.utf8))
        let delivery = NotificationDelivery(filter: filter)
        let content = UNMutableNotificationContent()
        content.userInfo = ["chatID": "b", "messageID": "$reaction"]
        delivery.begin(content: content) { result in
            precondition(result.title == "Alice (#launch, orbit-club)")
            precondition(result.subtitle.isEmpty && result.body == "Reacted ❤️ to “Ready”")
            precondition(result.userInfo["messageID"] as? String == "$original")
            precondition(result.userInfo["originalEventID"] as? String == "$reaction")
        }
        _ = delivery.prepare(reaction, workspace: filter.artwork(for: "b")?.discordServer)
        delivery.finish()
        precondition(reaction.preview?.notificationTitle(workspace: nil) == "Alice (#launch)")
        precondition(reaction.preview?.notificationTitle(workspace: "Orbit") == "Alice (#launch, Orbit)")
        let namedGroupJSON = reactionJSON.replacingOccurrences(of: "#launch", with: "Alice, Bob & Co")
        let namedGroup = try JSONDecoder().decode(NotificationDecision.self, from: Data(namedGroupJSON.utf8))
        precondition(namedGroup.preview?.notificationTitle(workspace: nil) == "Alice (Alice, Bob & Co)")
        let directJSON = reactionJSON.replacingOccurrences(of: "#launch", with: "Alice")
            .replacingOccurrences(of: #""isGroup":true"#, with: #""isGroup":false"#)
        let direct = try JSONDecoder().decode(NotificationDecision.self, from: Data(directJSON.utf8))
        precondition(direct.preview?.notificationTitle(workspace: "Orbit") == "Alice")
        precondition(direct.preview?.subtitle(isMention: false) == "")
        precondition(mention.preview?.notificationTitle(workspace: "Orbit") == "Sender")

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
        try check("open", suppressed: true) { try filter.saveRooms(Data(#"{"rooms":{"open":-1}}"#.utf8)) }
        precondition(filter.artwork(for: "a") == nil)
        filter.clear()
        try check("open", suppressed: false)
        // An unwritable logo cache must not interrupt push registration or mute updates.
        try FileManager.default.createDirectory(at: directory.appending(path: "notifications-icons.json"),
                                                withIntermediateDirectories: false)
        try filter.saveRooms(Data(#"{"rooms":{"open":-1},"artwork":{"open":{"icon":"mxc://test/A"}}}"#.utf8))
        try check("open", suppressed: true)
        print("Notification filter tests passed")
    }
}
