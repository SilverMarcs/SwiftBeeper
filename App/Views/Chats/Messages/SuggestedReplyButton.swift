import SwiftUI

/// One suggested reply, tinted like something to send.
struct SuggestedReplyButton: View {
    let text: String
    let isPicked: Bool
    /// Another reply was picked.
    let isDimmed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .chatFont(.subheadline)
                .fontWeight(.medium)
                .multilineTextAlignment(.leading)
                .foregroundStyle(isPicked ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                .padding(.horizontal, ChatVisualStyle.bubbleHorizontalPadding)
                .padding(.vertical, 7)
                .background(.tint.opacity(isPicked ? 1 : 0.12), in: .rect(cornerRadius: 16))
                .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .opacity(isDimmed ? 0.4 : 1)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityHint("Sends this reply")
    }
}
