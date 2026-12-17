import Foundation

struct Chat: AvatarChat, Codable, Equatable, Sendable {
    let id: String
    var title: String
    var unreadCount: Int
    /// Whether an unread message mentions the user.
    var hasUnreadMention: Bool?
    var participants: ChatParticipants?
    var preview: Message?
    var isMuted: Bool?
    var isPinned: Bool?
    var pinOrder: Double?
    var type: ChatKind?
    var isArchived: Bool?
    var isMarkedUnread: Bool?
    var accountID: String?
    var lastActivity: Date?
    var lastReadMessageSortKey: String?
    var imgURL: String?
    /// The room's bridge refuses edits, as some LinkedIn conversations do.
    var noMessageEdits: Bool?
    /// Seconds after sending that the room's bridge still accepts an edit,
    /// such as 900 on WhatsApp. Nil means no limit.
    var messageEditMaxAge: TimeInterval?

    var previewSenderName: String? { preview?.senderName }

    /// Preview source; see `Message.previewSource`.
    var previewText: String? {
        preview?.previewSource
    }

    /// SF Symbol for the preview's attachments, shown before the caption or
    /// attachment summary. Nil for text-only and deleted messages.
    var previewSymbol: String? {
        guard let preview, !preview.isDeletedMessage else { return nil }
        return preview.attachmentSymbol
    }

    /// The group-chat sender label shown before the preview: "You: " for the
    /// user's own messages, otherwise the sender's first name.
    var previewSenderPrefix: String {
        guard isGroupChat, let preview else { return "" }
        if preview.isSender { return "You: " }
        guard let firstName = preview.senderDisplayName.split(whereSeparator: \.isWhitespace).first else { return "" }
        return "\(firstName): "
    }

    func participant(with id: String) -> ChatParticipant? {
        participants?.items.first(where: { $0.id == id })
    }

    var lastActivityText: String? {
        lastActivity?.chatListText
    }
}
