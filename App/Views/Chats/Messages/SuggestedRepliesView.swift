import SwiftUI

/// The replies a message suggests, under its bubble: side by side when they
/// fit, or stacked. Picking one fills it in and fades the rest until the
/// suggestions expire; they return if sending fails.
struct SuggestedRepliesView: View {
    let suggestions: SuggestedReplies
    let chatID: String

    @Environment(ChatStore.self) private var chatStore
    /// The pick being sent, shown until the core reports it.
    @State private var pendingPickID: String?

    var body: some View {
        let pickedID = suggestions.pickedID ?? pendingPickID
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { buttons(pickedID: pickedID) }
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 6) { buttons(pickedID: pickedID) }
        }
        .allowsHitTesting(pickedID == nil)
        .animation(.snappy, value: pickedID)
        .sensoryFeedback(.selection, trigger: pendingPickID) { $1 != nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested replies")
    }

    private func buttons(pickedID: String?) -> some View {
        ForEach(suggestions.options) { option in
            SuggestedReplyButton(
                text: option.text,
                isPicked: option.id == pickedID,
                isDimmed: pickedID != nil && option.id != pickedID
            ) {
                pick(option)
            }
        }
    }

    private func pick(_ option: SuggestedReply) {
        guard pendingPickID == nil else { return }
        pendingPickID = option.id
        Task {
            if await !chatStore.votePoll(suggestions.pollID, in: chatID, answerIDs: [option.id]) {
                pendingPickID = nil
            }
        }
    }
}
