import SwiftUI

/// Fills outgoing bubbles with the app's accent color and incoming ones subtly.
/// A bookmarked message turns orange.
struct BubbleBackgroundModifier: ViewModifier {
    let isOutgoing: Bool
    @Environment(\.isHighlightedBubble) private var isHighlighted
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        Group {
            if isOutgoing {
                content.background(isHighlighted ? ChatVisualStyle.highlightFill.gradient : Color.accentColor.gradient)
            } else {
                content
                    .background {
                        // Only highlighted bubbles pay for the extra layer.
                        if isHighlighted {
                            ChatVisualStyle.highlightFill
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
