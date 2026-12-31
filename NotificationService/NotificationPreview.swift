import Foundation

/// A missing result means a fetch or decryption error. Only an explicit
/// suppression decision discards an otherwise eligible fallback.
struct NotificationDecision: Decodable, Sendable {
    let suppress: Bool?
    let preview: NotificationPreview?
    // These can survive a missing decryption key when the outer event
    // already identifies a mention or a followed thread.
    let mentionsMe: Bool?
    let followedThread: Bool?
    let threadRootID: String?
}

struct NotificationPreview: Decodable, Sendable {
    struct Participant: Decodable, Sendable {
        let id: String
        let name: String
    }

    let title: String
    let body: String
    let senderID: String
    let senderName: String
    let isGroup: Bool
    let avatar: Data?
    let recipients: [Participant]?
    let targetEventID: String?

    // Keep the room name separate for the messaging intent. A reaction uses
    // one heading so the original message has room on the lock screen.
    func notificationTitle(workspace: String?) -> String {
        guard targetEventID != nil, isGroup else { return title }
        var context = title
        if let workspace, !workspace.isEmpty, workspace != context {
            context += ", " + workspace
        }
        return "\(senderName) (\(context))"
    }

    func subtitle(isMention: Bool) -> String {
        if targetEventID != nil { return "" }
        if isMention {
            return isGroup ? String(localized: "\(senderName) mentioned you") : String(localized: "Mentioned you")
        }
        return isGroup ? senderName : ""
    }
}
