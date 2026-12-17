import Foundation

/// What a chat's avatar is drawn from, so the chat list, the share sheet and
/// Forward all show the same one.
protocol AvatarChat: Identifiable {
    var id: String { get }
    var title: String { get }
    var type: ChatKind? { get }
    var imgURL: String? { get }
    var participants: ChatParticipants? { get }
    /// The last message's sender, who names a chat that lists nobody else.
    var previewSenderName: String? { get }
}

extension AvatarChat {
    var isSingleChat: Bool { type == .single }
    var isGroupChat: Bool { type == .group }

    var displayTitle: String {
        title.isEmpty ? "Untitled Chat" : title
    }

    /// Everyone but the user, as far as the chat lists them.
    var otherParticipants: [ChatParticipant] {
        participants?.items.filter { $0.isSelf != true } ?? []
    }

    var otherParticipant: ChatParticipant? {
        participants?.items.first(where: { $0.isSelf != true })
    }

    /// The chat's own image, if it has one.
    var ownImageURL: String? {
        guard let url = imgURL?.trimmed, !url.isEmpty else { return nil }
        return url
    }

    /// The chat's own image, or the other person's outside group chats.
    var avatarURL: String? {
        ownImageURL ?? (isGroupChat ? nil : otherParticipant?.imgURL)
    }
}
