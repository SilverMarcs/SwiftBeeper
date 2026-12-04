import Foundation

extension APIClient {
    /// Sends copies of messages from one chat, as they read after any edits,
    /// to `chatID` in the order given, and returns once the server has them
    /// all. Media is reused rather than uploaded again; where the chat's
    /// network refuses captions, they follow the media as their own messages.
    static func forwardMessages(_ messageIDs: [String], from sourceChatID: String, to chatID: String) async throws {
        struct Arguments: Encodable { let chatID: String; let fromChatID: String; let messageIDs: [String] }
        try await executeRaw("forward-messages", arguments: Arguments(chatID: chatID, fromChatID: sourceChatID, messageIDs: messageIDs))
    }
}
