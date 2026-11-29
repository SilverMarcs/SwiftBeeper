import SwiftUI

/// Lets the reader drag the timeline left to show its messages' times: a
/// pan or trackpad swipe on iOS, a two-finger trackpad swipe on macOS.
///
/// Apply it to the scroll view's content, so on iOS the introspector sits
/// inside the `UIScrollView` it looks for.
struct RevealTimestampsOnSwipe: ViewModifier {
    /// False while the timeline focuses on a message.
    let isEnabled: Bool
    @State private var reveal = TimelineTimestampReveal()
    #if os(iOS)
    @State private var recognizer = TimelineTimestampPanRecognizer()
    #endif
    @Environment(\.chatTextScale) private var textScale
    @ScaledMetric(relativeTo: .caption) private var revealWidth: CGFloat = 64

    func body(content: Content) -> some View {
        content
            .environment(\.timelineTimestampReveal, reveal)
            .background {
                input.accessibilityHidden(true)
            }
            .onChange(of: revealWidth * textScale, initial: true) { _, width in
                reveal.width = width
            }
    }

    @ViewBuilder
    private var input: some View {
        #if os(iOS)
        EnclosingScrollViewIntrospector { scrollView in
            recognizer.reveal = reveal
            recognizer.install(in: scrollView)
        } onDetach: { scrollView in
            recognizer.remove(from: scrollView)
        }
        .onChange(of: isEnabled, initial: true) {
            recognizer.isEnabled = isEnabled
        }
        #else
        TimelineTimestampScrollMonitor(reveal: reveal, isEnabled: isEnabled)
        #endif
    }
}

extension View {
    /// Shows the rows' times while the timeline around this content is
    /// dragged left.
    func revealsTimestampsOnSwipe(isEnabled: Bool) -> some View {
        modifier(RevealTimestampsOnSwipe(isEnabled: isEnabled))
    }
}
