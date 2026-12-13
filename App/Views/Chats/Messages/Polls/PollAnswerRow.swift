import SwiftUI

/// One poll option: a check to vote with, its text, and once results show,
/// a bar of its share with the latest voters' faces and its count.
struct PollAnswerRow: View {
    let answer: PollAnswer
    /// The answer's latest voters, as the chat draws them.
    let voters: [ChatParticipant]
    let isSelected: Bool
    let allowsMultipleChoices: Bool
    let showsResults: Bool
    /// The share of voters who picked it, from 0 to 1.
    let fraction: Double
    /// Among the most picked answers of an ended poll.
    let isLeading: Bool
    let isInteractive: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isInteractive || isSelected {
                    Image(systemName: checkSymbol)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }

                Text(answer.text)
                    .chatFont(.body)
                    .fontWeight(isLeading ? .semibold : nil)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if showsResults {
                    ThreadParticipantsView(participants: voters)
                    Text(answer.voteCount, format: .number)
                        .chatFont(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(value: Double(answer.voteCount)))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(alignment: .leading) {
                if showsResults {
                    GeometryReader { proxy in
                        Rectangle()
                            .fill(.tint.opacity(isSelected || isLeading ? 0.22 : 0.12))
                            .frame(width: proxy.size.width * fraction)
                    }
                }
            }
            .background(colorScheme == .dark ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.background))
            .clipShape(.rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        // Not disabled: final results stay at full strength.
        .allowsHitTesting(isInteractive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(answer.text)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var checkSymbol: String {
        switch (allowsMultipleChoices, isSelected) {
        case (true, true): "checkmark.square.fill"
        case (true, false): "square"
        case (false, true): "checkmark.circle.fill"
        case (false, false): "circle"
        }
    }

    private var accessibilityValue: String {
        guard showsResults else { return "" }
        return answer.voteCount == 1 ? "1 vote" : "\(answer.voteCount) votes"
    }
}
