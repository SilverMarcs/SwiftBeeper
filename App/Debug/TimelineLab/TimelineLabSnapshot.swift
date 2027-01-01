#if DEBUG && os(iOS)
import SwiftUI

/// RELAY_TIMELINE_LAB_SNAPSHOT=1 replays the temporary resize seen when
/// leaving a landscape chat on iPad, first at the end and then in history.
struct TimelineLabSnapshot: ViewModifier {
    static let isEnabled = ProcessInfo.processInfo.environment["RELAY_TIMELINE_LAB_SNAPSHOT"] != nil

    let source: TimelineLabSource
    let log: TimelineLog
    @Environment(InputManager.self) private var inputManager
    @State private var phase = ScenePhase.active
    @State private var portrait = false

    func body(content: Content) -> some View {
        if Self.isEnabled {
            content
                .environment(\.scenePhase, phase)
                .frame(width: portrait ? 470 : 830, height: portrait ? 1100 : 740)
                .task { try? await run() }
        } else {
            content
        }
    }

    private func run() async throws {
        try await Task.sleep(for: .seconds(1.5))
        guard let view = TimelineLabProbe.currentTimeline() else {
            TimelineLabProbe.log("FAIL no timeline")
            exit(1)
        }
        let end = try await check(view, atEnd: true)
        let width = view.bounds.width
        portrait = true
        try await Task.sleep(for: .milliseconds(600))
        let resized = view.bounds.width < width
            && abs(view.contentOffset.y - TimelineLabProbe.restingRange(of: view).upperBound) <= 1
        TimelineLabProbe.log("foreground end=\(resized)")
        portrait = false
        try await Task.sleep(for: .milliseconds(600))

        // A real reveal updates the timeline's resting position, unlike
        // setting the native offset directly. Partially clip a long row.
        let middle = source.messages.dropFirst(source.messages.count / 3).prefix(10)
        guard let row = middle.max(by: { ($0.text?.count ?? 0) < ($1.text?.count ?? 0) }) else {
            TimelineLabProbe.log("FAIL no history row")
            exit(1)
        }
        source.messageRevealRequest = MessageRevealRequest(messageID: row.id, alignsTop: true)
        try await Task.sleep(for: .milliseconds(600))
        view.contentOffset.y += min(100, (log.frames[row.id]?.height ?? 0) / 2)
        try await Task.sleep(for: .milliseconds(400))
        let history = try await check(view, atEnd: false)
        portrait = true
        try await Task.sleep(for: .milliseconds(600))
        let keptRow = isVisible(row, in: view)
        TimelineLabProbe.log("foreground history=\(keptRow)")

        let composer = inputManager.composer(for: ComposerTarget(chatID: source.chat.id))
        composer.reply(to: row, afterContextMenu: false)
        try await Task.sleep(for: .seconds(1))
        portrait = false
        try await Task.sleep(for: .milliseconds(600))
        let keptReply = isVisible(row, in: view)
        TimelineLabProbe.log("foreground reply=\(keptReply)")
        let passed = end && history && resized && keptRow && keptReply
        TimelineLabProbe.log(passed ? "PASS" : "FAIL")
        exit(passed ? 0 : 1)
    }

    private func isVisible(_ message: Message, in view: UIScrollView) -> Bool {
        guard let frame = log.frames[message.id] else { return false }
        return frame.maxY > 0 && frame.minY < view.bounds.height - view.adjustedContentInset.top - view.adjustedContentInset.bottom
    }

    private func check(_ view: UIScrollView, atEnd: Bool) async throws -> Bool {
        let name = atEnd ? "end" : "history"
        let before = view.contentOffset.y
        let width = view.bounds.width
        TimelineLabProbe.probe("\(name) before")
        phase = .inactive
        try await Task.sleep(for: .milliseconds(150))
        phase = .background
        try await Task.sleep(for: .milliseconds(350))
        portrait = true
        try await Task.sleep(for: .milliseconds(350))
        let keptWidth = view.bounds.width == width
        TimelineLabProbe.probe("\(name) portrait")
        portrait = false
        try await Task.sleep(for: .milliseconds(500))
        phase = .inactive
        try await Task.sleep(for: .milliseconds(250))
        phase = .active
        try await Task.sleep(for: .milliseconds(500))
        TimelineLabProbe.probe("\(name) after")
        let expected = atEnd ? TimelineLabProbe.restingRange(of: view).upperBound : before
        TimelineLabProbe.log("\(name) keptWidth=\(keptWidth) expected=\(expected) actual=\(view.contentOffset.y)")
        return keptWidth && abs(view.contentOffset.y - expected) <= 1
    }
}
#endif
