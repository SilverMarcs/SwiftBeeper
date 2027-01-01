import SwiftUI

/// Record changes to the inputs that can move a Relay timeline, even when
/// none of the explicit scroll handlers runs.
struct TimelineDiagnostics<Source: TimelineSource>: ViewModifier {
    let log: TimelineLog
    let source: Source
    let composer: Composer
    let rows: Int
    let first: String?
    let last: String?
    let unread: String?
    let sending: Bool

    @Environment(ChatStore.self) private var chatStore
    @Environment(\.scenePhase) private var scenePhase

    private struct Layout: Equatable {
        let logID: ObjectIdentifier
        let window: UUID
        let loaded: Bool
        let loading: Bool
        let older: Bool
        let server: Bool
        let newer: Bool
        let rows: Int
        let first: String?
        let last: String?
        let unread: String?
        let typing: Bool
        let sending: Bool
        let focused: Bool
        let activeMessage: String?
        let threadPresented: Bool
    }

    func body(content: Content) -> some View {
        let layout = Layout(
            logID: ObjectIdentifier(log), window: source.timelineWindowID,
            loaded: source.hasLoadedTimeline, loading: source.isLoadingTimeline,
            older: source.isLoadingOlderTimeline, server: source.canLoadServerHistory, newer: source.hasMoreNewerTimeline,
            rows: rows, first: first, last: last, unread: unread,
            typing: source.typingBubble != nil, sending: sending, focused: composer.isFocused,
            activeMessage: composer.activeMessage?.id, threadPresented: chatStore.isThreadPresented
        )
        content
            .onChange(of: layout, initial: true) {
                log.note("layout window=\(TimelineLog.tag(layout.window.uuidString)) loaded=\(layout.loaded) loading=\(layout.loading)"
                    + " loadingOlder=\(layout.older) serverHistory=\(layout.server) moreNewer=\(layout.newer)"
                    + " rows=\(rows) first=\(TimelineLog.tag(first)) last=\(TimelineLog.tag(last)) unread=\(TimelineLog.tag(unread))"
                    + " typing=\(layout.typing) sending=\(sending) focus=\(layout.focused)"
                    + " replyOrEdit=\(TimelineLog.tag(layout.activeMessage)) threadPresented=\(layout.threadPresented)")
            }
            .onChange(of: scenePhase, initial: true) { log.note("scene=\(scenePhase)") }
            .onDisappear { log.note("disappear") }
    }
}
