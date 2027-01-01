#if os(iOS)
import SwiftUI

/// Moves the timeline with the composer as the keyboard shows and hides. See
/// `TimelineKeyboardFollower`.
///
/// Apply it to the scroll view's content, so the introspector sits inside
/// the `UIScrollView` it looks for.
struct FollowComposerOnKeyboard: ViewModifier {
    let composer: Composer
    let restingPosition: TimelineRestingPosition
    let log: TimelineLog
    @State private var follower = TimelineKeyboardFollower()

    func body(content: Content) -> some View {
        content
            .background {
                EnclosingScrollViewIntrospector { scrollView in
                    // Reply and edit scroll to their message, not the newest,
                    // and a timeline the reader scrolled back through stays put.
                    follower.followsLatest = { [composer, restingPosition] in
                        composer.activeMessage == nil && restingPosition.isAtEnd
                    }
                    log.scrollView = scrollView
                    follower.attach(to: scrollView)
                } onDetach: { scrollView in
                    follower.detach(from: scrollView)
                }
                .accessibilityHidden(true)
            }
    }
}

extension View {
    /// Keeps the timeline moving with the composer as the keyboard shows and
    /// hides, and as the composer grows and shrinks with the draft.
    func followsComposerOnKeyboard(_ composer: Composer, restingPosition: TimelineRestingPosition, log: TimelineLog) -> some View {
        modifier(FollowComposerOnKeyboard(composer: composer, restingPosition: restingPosition, log: log))
    }
}
#endif
