import Foundation
import Observation

/// The forward sheet's state: the picked chats, and sending the messages to
/// each of them.
@MainActor
@Observable
final class ForwardModel {
    let messages: [Message]
    let picker = ChatPickerModel(allowsMultipleSelection: true)
    private(set) var isSending = false
    private(set) var errorMessage: String?

    /// Chats the server already has the messages in, so retrying after a
    /// failure part way through doesn't send them twice.
    @ObservationIgnored private var forwardedChatIDs: Set<String> = []

    init(messages: [Message]) {
        self.messages = messages
    }

    /// Every message comes from the chat whose menu offered Forward.
    private var sourceChatID: String {
        messages[0].chatID
    }

    var canSend: Bool {
        !picker.selectedChats.isEmpty && !isSending
    }

    /// Sends every message to every picked chat, and reports whether all of
    /// them arrived. A failure stops there and shows its error; sending again
    /// picks up where it stopped.
    func send() async -> Bool {
        guard canSend else { return false }
        isSending = true
        errorMessage = nil
        // Leaving the app mid-forward waits for it, as it does for a send.
        await MatrixRuntime.shared.hold()
        let succeeded = await forwardAll(to: picker.selectedChats)
        await MatrixRuntime.shared.release()
        isSending = false
        return succeeded
    }

    private func forwardAll(to chats: [PickerChat]) async -> Bool {
        do {
            for chat in chats where !forwardedChatIDs.contains(chat.id) {
                try await APIClient.forwardMessages(messages.map(\.id), from: sourceChatID, to: chat.id)
                forwardedChatIDs.insert(chat.id)
                await SentMessageDonation.donate(chat)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
