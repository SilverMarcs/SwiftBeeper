import SwiftUI

/// Fills outgoing bubbles with the app's accent color and incoming ones subtly.
/// A highlighted message (bookmarked, or the open thread's root) turns orange.
struct BubbleBackgroundModifier: ViewModifier {
    let isOutgoing: Bool
    @Environment(\.isHighlightedBubble) private var isHighlighted
    @Environment(\.colorScheme) private var colorScheme

    /// Orange for highlighted bubbles: yours filled with it, others washed
    /// with it over their subtle fill.
    private static let highlightFill = Color(red: 0.93, green: 0.48, blue: 0.12)

    func body(content: Content) -> some View {
        Group {
            if isOutgoing {
                content.background(isHighlighted ? Self.highlightFill.gradient : Color.accentColor.gradient)
            } else {
                content
                    .background {
                        // Only highlighted bubbles pay for the extra layer.
                        if isHighlighted {
                            Self.highlightFill
                                .opacity(colorScheme == .dark ? 0.14 : 0.16)
                                .transition(.opacity)
                        }
                    }
                    .subtleBackground()
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isHighlighted)
    }
}
