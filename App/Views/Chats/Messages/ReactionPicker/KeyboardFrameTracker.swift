#if os(iOS)
import UIKit

/// Where the software keyboard ends up, as its notifications report it. The
/// window's keyboard layout guide stays empty until something lays out
/// against it.
@MainActor
final class KeyboardFrameTracker {
    static let shared = KeyboardFrameTracker()

    /// The keyboard's frame in screen coordinates. Hiding moves it below the
    /// screen.
    private var screenFrame: CGRect?

    private init() {
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { notification in
            let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            MainActor.assumeIsolated { Self.shared.screenFrame = frame }
        }
    }

    /// The top of the keyboard where it covers `window`, if it does.
    func top(in window: UIWindow) -> CGFloat? {
        guard let screenFrame else { return nil }
        let frame = window.convert(screenFrame, from: window.screen.coordinateSpace)
        let covered = frame.intersection(window.bounds)
        // A floating or undocked iPad keyboard leaves the bottom edge free.
        guard !covered.isEmpty, covered.maxY >= window.bounds.maxY - 1 else { return nil }
        return covered.minY
    }
}
#endif
