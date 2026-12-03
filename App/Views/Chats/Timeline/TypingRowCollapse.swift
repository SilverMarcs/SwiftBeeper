import SwiftUI

/// Closes up a typing row that ended with no message, so the rows above
/// slide down into its space before it's removed.
struct TypingRowCollapse: ViewModifier {
    let isCollapsed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fraction: CGFloat = 1

    func body(content: Content) -> some View {
        CollapsingRowLayout(fraction: fraction) {
            content
        }
        .onChange(of: isCollapsed, initial: true) { _, collapsed in
            let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: ChatVisualStyle.typingRowCollapseDuration)
            withAnimation(collapsed ? animation : nil) {
                fraction = collapsed ? 0 : 1
            }
        }
    }
}
