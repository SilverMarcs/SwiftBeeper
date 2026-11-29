#if os(iOS)
import UIKit

/// Drives a `TimelineTimestampReveal` from pans and trackpad swipes that start
/// mostly leftward, alongside the timeline's own scrolling.
@MainActor
final class TimelineTimestampPanRecognizer: NSObject, UIGestureRecognizerDelegate {
    var reveal: TimelineTimestampReveal?

    /// False while the timeline focuses on a message.
    var isEnabled = true {
        didSet { recognizer.isEnabled = isEnabled }
    }

    private lazy var recognizer: UIPanGestureRecognizer = {
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(panned))
        recognizer.allowedScrollTypesMask = .continuous
        recognizer.delegate = self
        return recognizer
    }()

    func install(in scrollView: UIScrollView) {
        guard recognizer.view !== scrollView else { return }
        recognizer.view?.removeGestureRecognizer(recognizer)
        scrollView.addGestureRecognizer(recognizer)
    }

    func remove(from scrollView: UIScrollView) {
        guard recognizer.view === scrollView else { return }
        scrollView.removeGestureRecognizer(recognizer)
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            reveal?.drag(to: -recognizer.translation(in: recognizer.view).x)
        default:
            reveal?.release()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A slider, such as a voice message's, drags by itself.
        !(touch.view is UIControl)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: pan.view)
        return velocity.x < 0 && -velocity.x > abs(velocity.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
#endif
