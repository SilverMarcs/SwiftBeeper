#if os(macOS)
import AppKit

/// Watches the window's scroll events for `TimelineTimestampScrollMonitor`.
final class TimelineTimestampScrollMonitorView: NSView {
    private enum Swipe {
        /// Fingers down, direction not yet clear.
        case undecided(dx: CGFloat, dy: CGFloat)
        case revealing(distance: CGFloat)
        /// A scroll or a swipe the other way, left to the timeline.
        case ignored
    }

    private let reveal: TimelineTimestampReveal
    private var monitor: Any?
    private var swipe: Swipe = .ignored
    var isEnabled = true {
        didSet { if !isEnabled { end() } }
    }

    init(reveal: TimelineTimestampReveal) {
        self.reveal = reveal
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return end() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    private func handle(_ event: NSEvent) {
        if event.phase.contains(.began) {
            let point = convert(event.locationInWindow, from: nil)
            let isOverTimeline = event.window === window && visibleRect.contains(point)
            swipe = isEnabled && isOverTimeline ? .undecided(dx: 0, dy: 0) : .ignored
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            return end()
        }
        guard event.phase.contains(.changed) || event.phase.contains(.began) else { return }

        // The content follows the scroll direction the reader has set.
        let dx = event.scrollingDeltaX
        switch swipe {
        case .undecided(let totalX, let totalY):
            let x = totalX + dx, y = totalY + event.scrollingDeltaY
            guard abs(x) + abs(y) > 4 else {
                swipe = .undecided(dx: x, dy: y)
                return
            }
            swipe = -x > abs(y) ? .revealing(distance: -x) : .ignored
        case .revealing(let distance):
            swipe = .revealing(distance: distance - dx)
        case .ignored:
            return
        }
        if case .revealing(let distance) = swipe {
            reveal.drag(to: distance)
        }
    }

    private func end() {
        swipe = .ignored
        reveal.release()
    }
}
#endif
