import SwiftUI

/// How far the reader drags the timeline left to show each message's time,
/// as in Messages: a pan or a two-finger trackpad swipe. The rows spring
/// back when the fingers lift.
@MainActor @Observable
final class TimelineTimestampReveal {
    /// The leftward drag in points, from zero at rest up to `width`.
    private(set) var distance: CGFloat = 0
    /// Room for a time and the gap before it.
    var width: CGFloat = 64

    func drag(to distance: CGFloat) {
        let distance = min(max(0, distance), width)
        if distance != self.distance { self.distance = distance }
    }

    func release() {
        guard distance > 0 else { return }
        withAnimation(.smooth(duration: 0.3)) { distance = 0 }
    }
}

extension EnvironmentValues {
    /// The timeline's drag to show message times. Nil outside the timeline.
    @Entry var timelineTimestampReveal: TimelineTimestampReveal?
}
