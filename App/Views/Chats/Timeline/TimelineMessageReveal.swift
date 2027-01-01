import SwiftUI

/// A reveal belongs to this viewport and request. Switching chats, windows
/// or targets cancels it before it can scroll or complete another request.
struct TimelineMessageReveal<Source: TimelineSource>: ViewModifier {
    let source: Source
    let log: TimelineLog
    let entries: [TimelineEntry]
    let proxy: TimelineScrollProxy
    let frames: TimelineRowFrames
    let topInset: CGFloat
    let willReveal: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .task(id: source.messageRevealRequest) {
                guard let request = source.messageRevealRequest, source.hasLoadedTimeline else { return }
                let tag = TimelineLog.tag(request.messageID)
                log.note("reveal message=\(tag) mention=\(request.isMention) top=\(request.alignsTop)")
                guard entries.contains(where: { $0.messages.contains { $0.id == request.messageID } }) else {
                    log.note("reveal missing message=\(tag)")
                    source.finishMessageReveal(request, reached: false)
                    return
                }
                let rowID = TimelineEntry.rowID(for: request.messageID, in: entries)
                do {
                    // Opening at unread positions the visible page immediately;
                    // only explicit jumps wait for their new rows to settle.
                    if !request.alignsTop {
                        try await Task.sleep(for: .milliseconds(150))
                    }
                    try Task.checkCancellation()
                    guard source.messageRevealRequest?.id == request.id else { return }
                    willReveal()
                    log.note("request reveal row=\(TimelineLog.tag(rowID))")
                    let anchor: UnitPoint = request.alignsTop ? .top : .center
                    withAnimation(reduceMotion || request.alignsTop ? nil : .easeInOut(duration: 0.3)) {
                        proxy.scrollTo(rowID, anchor: anchor)
                    }
                    try await Task.sleep(for: .milliseconds(request.alignsTop ? 50 : 350))
                    guard source.messageRevealRequest?.id == request.id else { return }
                    if !frames.isVisible(rowID, below: topInset) {
                        // A lazy row can settle after the first scroll resolves.
                        // Retry once at its measured position without animation.
                        log.note("request reveal retry row=\(TimelineLog.tag(rowID))")
                        proxy.scrollTo(rowID, anchor: anchor)
                        try await Task.sleep(for: .milliseconds(100))
                        guard source.messageRevealRequest?.id == request.id else { return }
                    }
                    let reached = frames.isVisible(rowID, below: topInset)
                    log.note("reveal message=\(tag) reached=\(reached)")
                    source.finishMessageReveal(request, reached: reached)
                } catch {
                    // Cancellation leaves the new viewport and request alone.
                }
            }
    }
}
