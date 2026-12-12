#if os(iOS)
import QuartzCore

/// An invisible layer that calls back from inside a Core Animation commit's
/// display phase, once asked with `setNeedsCommitCallback()`: after SwiftUI
/// has laid out and animated the frame being committed, and before it
/// reaches the render server.
final class CommitCallbackLayer: CALayer {
    var onCommit: (() -> Void)?

    override init() {
        super.init()
        frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        opacity = 0
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func setNeedsCommitCallback() {
        setNeedsDisplay()
    }

    /// Runs `onCommit` instead of drawing.
    override func display() {
        MainActor.assumeIsolated { onCommit?() }
    }

    override func action(forKey event: String) -> (any CAAction)? {
        nil
    }
}
#endif
