import Foundation

extension ChatStore {
    /// Lets iOS suggest this chat in the share sheet.
    func donateSentMessage(to chatID: String) {
        guard let chat = chat(byID: chatID) else { return }
        Task { await SentMessageDonation.donate(chat) }
    }
}
