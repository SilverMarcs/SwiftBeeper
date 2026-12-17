import Foundation

/// A missing result means a fetch or decryption error. Only an explicit
/// suppression decision discards an otherwise eligible fallback.
struct NotificationDecision: Decodable, Sendable {
    let suppress: Bool?
    let preview: NotificationPreview?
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
    let mentionsMe: Bool?
    /// The thread a reply belongs to; opening the notification shows it.
    let threadRootID: String?

    func subtitle(isMention: Bool) -> String {
        if isMention {
            return isGroup ? String(localized: "\(senderName) mentioned you") : String(localized: "Mentioned you")
        }
        return isGroup ? senderName : ""
    }
}
