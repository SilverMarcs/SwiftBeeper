#if os(macOS)
import SwiftUI

/// Drives a `TimelineTimestampReveal` from two-finger trackpad swipes over
/// the timeline that start mostly leftward. A mouse wheel has no gesture
/// phases, so it never reveals. The events still reach the scroll view.
struct TimelineTimestampScrollMonitor: NSViewRepresentable {
    let reveal: TimelineTimestampReveal
    let isEnabled: Bool

    func makeNSView(context: Context) -> TimelineTimestampScrollMonitorView {
        TimelineTimestampScrollMonitorView(reveal: reveal)
    }

    func updateNSView(_ view: TimelineTimestampScrollMonitorView, context: Context) {
        view.isEnabled = isEnabled
    }
}
#endif
