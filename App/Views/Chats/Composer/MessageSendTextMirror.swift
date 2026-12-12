#if os(iOS)
import SwiftUI

/// The sent bubble's own text, shown in the flight without drawing it again:
/// the hidden bubble in the timeline has already drawn it, and its layers'
/// contents are shown here too. Laid out at the bubble's size.
///
/// The flight redraws it every frame, which refreshes the copies in that
/// frame's commit.
struct MessageSendTextMirror: UIViewRepresentable {
    /// The real bubble, in global coordinates.
    let bubble: CGRect
    /// A picture of the text, for when the bubble's layers can't be found.
    let fallback: () -> MessageSendPicture?

    func makeUIView(context: Context) -> MessageSendTextMirrorView {
        MessageSendTextMirrorView()
    }

    func updateUIView(_ view: MessageSendTextMirrorView, context: Context) {
        view.bubble = bubble
        view.fallback = fallback
        view.setNeedsCommitCallback()
    }
}
#endif
