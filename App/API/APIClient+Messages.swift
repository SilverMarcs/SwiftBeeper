import Foundation

extension APIClient {
    static func resolveMedia(chatID: String, messageID: String) async throws {
        try await executeRaw("resolve-media", arguments: MessageArguments(chatID: chatID, messageID: messageID))
    }

    /// The newest page of messages, the page older than `cursor`, the page
    /// newer than `after`, or a page centered on the message `around`.
    static func listMessages(
        chatID: String,
        cursor: String? = nil,
        after: String? = nil,
        around: String? = nil
    ) async throws -> ListMessagesOutput {
        struct Arguments: Encodable { let chatID: String; let cursor: String?; let after: String?; let around: String? }
        return try await execute("list-messages", arguments: Arguments(chatID: chatID, cursor: cursor, after: after, around: around))
    }

    /// Fetches older history from the server into the local database, where
    /// `listMessages` pages it.
    static func loadServerHistory(chatID: String) async throws -> LoadServerHistoryOutput {
        struct Arguments: Encodable { let chatID: String }
        return try await execute("load-server-history", arguments: Arguments(chatID: chatID))
    }

    /// Sends a message, in `threadRootID`'s thread when given, and returns
    /// once the server has it. `alsoSendToChat` shows a thread reply in the
    /// main timeline too.
    static func sendMessage(
        chatID: String,
        text: String?,
        replyToMessageID: String? = nil,
        threadRootID: String? = nil,
        alsoSendToChat: Bool = false,
        attachment: MessageAttachmentInput? = nil,
        mentions: [ComposerMention] = []
    ) async throws -> SendMessageOutput {
        struct Arguments: Encodable {
            let chatID: String
            let text: String?
            let replyToMessageID: String?
            let threadRootID: String?
            let alsoSendToChat: Bool
            let attachment: MessageAttachmentInput?
            let mentions: [ComposerMention]
        }
        return try await execute("send-message", arguments: Arguments(
            chatID: chatID, text: text, replyToMessageID: replyToMessageID, threadRootID: threadRootID,
            alsoSendToChat: alsoSendToChat, attachment: attachment, mentions: mentions
        ))
    }

    /// Specific messages from the local database, such as quoted messages
    /// older than the loaded timeline. IDs it doesn't store are absent.
    static func getMessages(chatID: String, messageIDs: [String]) async throws -> [Message] {
        struct Arguments: Encodable { let chatID: String; let messageIDs: [String] }
        let output: GetMessagesOutput = try await execute("get-messages", arguments: Arguments(chatID: chatID, messageIDs: messageIDs))
        return output.items
    }

    /// The roots of the chat's threads with replies you haven't seen, the most
    /// recently active first.
    static func listUnreadThreads(chatID: String) async throws -> [Message] {
        struct Arguments: Encodable { let chatID: String }
        let output: GetMessagesOutput = try await execute("list-unread-threads", arguments: Arguments(chatID: chatID))
        return output.items
    }

    /// Marks the thread as read, clearing its unread dot on every device.
    static func markThreadSeen(chatID: String, threadRootID: String) async throws {
        try await executeRaw("mark-thread-seen", arguments: ThreadArguments(chatID: chatID, threadRootID: threadRootID))
    }

    /// A thread's root and replies from the local database.
    static func listThread(chatID: String, threadRootID: String) async throws -> ListThreadOutput {
        try await execute("list-thread", arguments: ThreadArguments(chatID: chatID, threadRootID: threadRootID))
    }

    /// Fetches a thread's root and replies from the server into the local
    /// database, where `listThread` reads them.
    static func loadThreadHistory(chatID: String, threadRootID: String) async throws {
        try await executeRaw("load-thread-history", arguments: ThreadArguments(chatID: chatID, threadRootID: threadRootID))
    }

    static func editMessage(chatID: String, messageID: String, text: String, mentions: [ComposerMention] = []) async throws {
        struct Arguments: Encodable {
            let chatID: String
            let messageID: String
            let text: String
            let mentions: [ComposerMention]
        }
        try await executeRaw("edit-message", arguments: Arguments(chatID: chatID, messageID: messageID, text: text, mentions: mentions))
    }

    /// `shortcode` names a custom emoji whose key is its mxc:// image.
    static func addReaction(chatID: String, messageID: String, reactionKey: String, shortcode: String? = nil) async throws {
        try await executeRaw("add-reaction", arguments: ReactionArguments(
            chatID: chatID, messageID: messageID, reactionKey: reactionKey, shortcode: shortcode
        ))
    }

    static func removeReaction(chatID: String, messageID: String, reactionKey: String) async throws {
        try await executeRaw("remove-reaction", arguments: ReactionArguments(chatID: chatID, messageID: messageID, reactionKey: reactionKey))
    }

    /// Replaces the user's vote on a poll; no answers withdraws it.
    static func votePoll(chatID: String, messageID: String, answerIDs: [String]) async throws {
        struct Arguments: Encodable { let chatID: String; let messageID: String; let answerIDs: [String] }
        try await executeRaw("vote-poll", arguments: Arguments(chatID: chatID, messageID: messageID, answerIDs: answerIDs))
    }

    static func deleteMessage(chatID: String, messageID: String) async throws {
        try await executeRaw("delete-message", arguments: MessageArguments(chatID: chatID, messageID: messageID))
    }
}

private struct ThreadArguments: Encodable {
    let chatID: String
    let threadRootID: String
}

private struct MessageArguments: Encodable {
    let chatID: String
    let messageID: String
}

private struct ReactionArguments: Encodable {
    let chatID: String
    let messageID: String
    let reactionKey: String
    var shortcode: String? = nil
}
