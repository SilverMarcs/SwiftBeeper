import SwiftUI

/// A poll as Messages draws one: the question over a stack of options, each
/// tappable to vote, with how many picked it and who. Voting is the caller's.
struct PollCardView: View {
    let question: String?
    let poll: Poll
    /// How the chat draws a voter, such as with the user's own photo.
    var displayedVoter: (ChatParticipant) -> ChatParticipant = { $0 }
    /// Called with the answer tapped, until the poll ends.
    let onSelect: (PollAnswer) -> Void

    var body: some View {
        let leading = poll.hasEnded ? poll.leadingAnswerIDs : []
        VStack(alignment: .leading, spacing: 10) {
            if let question {
                Text(question)
                    .chatFont(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 6) {
                ForEach(poll.answers) { answer in
                    PollAnswerRow(
                        answer: answer,
                        voters: (answer.voters ?? []).map(displayedVoter),
                        isSelected: poll.mySelections.contains(answer.id),
                        allowsMultipleChoices: poll.allowsMultipleChoices,
                        showsResults: showsCounts,
                        fraction: fraction(of: answer),
                        isLeading: leading.contains(answer.id),
                        isInteractive: !poll.hasEnded
                    ) {
                        onSelect(answer)
                    }
                }
            }

            if let footer {
                Text(footer)
                    .chatFont(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(poll.voterCount)))
            }
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .animation(.snappy, value: poll)
    }

    /// Counts show once anyone voted; before that, zeros are only noise.
    private var showsCounts: Bool {
        poll.showsResults && poll.voterCount > 0
    }

    /// The vote total and, for multiple choice, the limit; nil when there's
    /// nothing to say yet.
    private var footer: String? {
        let votes = poll.voterCount == 1 ? "1 vote" : "\(poll.voterCount) votes"
        if poll.hasEnded { return poll.voterCount > 0 ? "Final results · \(votes)" : "Poll ended" }
        var parts: [String] = []
        if !poll.showsResults {
            parts.append("Results show when the poll ends")
        } else if showsCounts {
            parts.append(votes)
        }
        if poll.allowsMultipleChoices { parts.append("Choose up to \(poll.maxSelections)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The share of voters who picked the answer, for its bar.
    private func fraction(of answer: PollAnswer) -> Double {
        guard poll.voterCount > 0 else { return 0 }
        return Double(answer.voteCount) / Double(poll.voterCount)
    }

    #if os(macOS)
    static let maxWidth: CGFloat = 300
    #else
    static let maxWidth: CGFloat = 280
    #endif
}
