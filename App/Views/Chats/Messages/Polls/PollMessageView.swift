import SwiftUI

/// A poll message's bubble. Like Messages, it's the neutral card on either
/// side. A vote shows at once and is replaced by the counted one when the
/// core reports it, or undone if sending fails.
struct PollMessageView: View {
    let message: Message
    let poll: Poll
    let chat: Chat

    @Environment(ChatStore.self) private var chatStore
    @Environment(\.messageBubbleJoins) private var joins
    /// The vote being sent, shown until the counted vote arrives.
    @State private var pendingSelections: [String]?

    var body: some View {
        let shown = pendingSelections.map { poll.withMySelections($0) } ?? poll
        PollCardView(
            poll: shown,
            displayedVoter: { chatStore.displayedParticipant($0, in: chat) },
            onSelect: { answer in
                vote(shown.selections(toggling: answer.id, from: shown.mySelections))
            }
        ) {
            // Rendered like a text bubble, Markdown and all, on the card's
            // neutral fill.
            if let question = message.visibleText {
                MessageTextView(
                    text: question,
                    isOutgoing: false,
                    expansionID: message.id,
                    isRoomMention: message.isRoomMention == true
                )
            }
        }
        .padding(.horizontal, ChatVisualStyle.bubbleHorizontalPadding)
        .padding(.vertical, ChatVisualStyle.bubbleVerticalPadding + 2)
        .background {
            Color.clear.bubbleBackground(isOutgoing: false)
        }
        .clipShape(ChatVisualStyle.bubbleShape(isOutgoing: message.isSender, joins: joins))
        .onChange(of: poll.mySelections) {
            pendingSelections = nil
        }
        .sensoryFeedback(.selection, trigger: shown.mySelections)
    }

    private func vote(_ selections: [String]) {
        guard selections != (pendingSelections ?? poll.mySelections) else { return }
        pendingSelections = selections
        Task {
            if await !chatStore.votePoll(message.id, in: message.chatID, answerIDs: selections) {
                pendingSelections = nil
            }
        }
    }
}
