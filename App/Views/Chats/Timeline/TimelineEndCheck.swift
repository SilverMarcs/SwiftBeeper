#if os(macOS)
/// Whether a jump to the end left the timeline blank. The jump lands where
/// the lazy stack estimated the newest rows; when they measure shorter,
/// SwiftUI pulls the offset in but can lay out none of the rows now in view,
/// and the chat stays blank until the reader scrolls. Scrolling again doesn't
/// lay them out, but a new lazy stack does.
///
/// A plain class rather than view state, so rows appearing never re-render
/// the timeline.
@MainActor
final class TimelineEndCheck {
    /// The rows the lazy stack has laid out.
    var laidOut: Set<String> = []
    /// A jump to the end is waiting for the timeline to stop moving.
    var isArmed = false
    /// The stack was laid out afresh since the chat opened, which is enough.
    var hasRebuilt = false
    var pending: Task<Void, Never>?

    func cancel() {
        isArmed = false
        pending?.cancel()
    }
}
#endif
