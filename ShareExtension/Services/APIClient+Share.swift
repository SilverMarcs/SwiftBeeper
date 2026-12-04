import Foundation

extension APIClient {
    /// Sends and returns once the server has the message.
    static func shareMessage(chatID: String, text: String?, attachment: MessageAttachmentInput?) async throws {
        struct Arguments: Encodable {
            let chatID: String
            let text: String?
            let attachment: MessageAttachmentInput?
        }
        try await executeRaw("share-message", arguments: Arguments(chatID: chatID, text: text, attachment: attachment))
    }
}
