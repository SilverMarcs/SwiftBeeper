#if DEBUG && os(iOS)
import QuartzCore
import UIKit

/// Opens the lab's chats one after another (`RELAY_TIMELINE_LAB_CYCLES=n`)
/// and logs where the timeline rests against where it can scroll, and how
/// much of its visible content has drawn rows: after opening, with the
/// software keyboard up and down, and as messages are sent and received.
/// `RELAY_TIMELINE_LAB_STALL=<ms>` blocks the main thread at random around
/// opens. Writes Documents/timeline-lab.log, then exits.
@MainActor
enum TimelineLabProbe {
    private static let handle: FileHandle? = {
        let url = URL.documentsDirectory.appending(path: "timeline-lab.log")
        FileManager.default.createFile(atPath: url.path(), contents: nil)
        return try? FileHandle(forWritingTo: url)
    }()

    static func log(_ line: String) {
        handle?.write(Data(String(format: "%.3f %@\n", CACurrentMediaTime(), line).utf8))
    }

    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static func run() async {
        if TimelineLabSnapshot.isEnabled {
            let fixture = environment["RELAY_TIMELINE_LAB_FIXTURES"].flatMap(TimelineLabFixture.init(rawValue:)) ?? .uneven
            TimelineLabController.shared.open(fixture, loadDelay: .milliseconds(300))
            return
        }
        guard let cycles = Int(environment["RELAY_TIMELINE_LAB_CYCLES"] ?? "")
            ?? (["TYPING", "KBLOOP", "MENU", "FLIGHT", "TEXTCMP"].contains { environment["RELAY_TIMELINE_LAB_" + $0] != nil } ? 0 : nil) else { return }
        useSoftwareKeyboard()
        var generator = TimelineLabRandom(seed: UInt64(environment["RELAY_TIMELINE_LAB_SEED"] ?? "") ?? 7)
        let controller = TimelineLabController.shared
        let fixtures = environment["RELAY_TIMELINE_LAB_FIXTURES"]?.split(separator: ",").compactMap { TimelineLabFixture(rawValue: String($0)) }
            ?? TimelineLabFixture.allCases
        try? await Task.sleep(for: .seconds(1.5))
        // RELAY_TIMELINE_LAB_TYPING=1: typing starts and stops, then starts
        // and hands its row to a message, with pauses to record the screen.
        if environment["RELAY_TIMELINE_LAB_TYPING"] != nil {
            let source = controller.open(fixtures[0])
            try? await Task.sleep(for: .seconds(3))
            GeometryTracker.shared.start(label: "typing", until: CACurrentMediaTime() + 25)
            for round in 0..<2 {
                log("TYPING start \(round)")
                source.startTyping()
                try? await Task.sleep(for: .seconds(2.5))
                log("TYPING stop \(round)")
                source.stopTyping()
                try? await Task.sleep(for: .seconds(2.5))
                log("TYPING start-handoff \(round)")
                source.startTyping()
                try? await Task.sleep(for: .seconds(2.5))
                log("TYPING handoff \(round)")
                source.receiveFromTyping(words: 8)
                try? await Task.sleep(for: .seconds(2.5))
            }
            log("DONE")
            exit(0)
        }
        // RELAY_TIMELINE_LAB_KBLOOP=<n>: the keyboard shows and hides n
        // times over a long chat, logging the composer's gap every frame.
        if let loops = Int(environment["RELAY_TIMELINE_LAB_KBLOOP"] ?? "") {
            let fixture = fixtures[0]
            controller.open(fixture, loadDelay: .milliseconds(300))
            try? await Task.sleep(for: .seconds(2))
            await scrollToEnd()
            GeometryTracker.shared.start(label: fixture.rawValue, until: CACurrentMediaTime() + Double(loops) * 2.6 + 1)
            // Replay the extra bottom inset seen after a keyboard dismissal
            // on device. Use a scrollable fixture with the software keyboard.
            let replayOvershoot = environment["RELAY_TIMELINE_LAB_KBOVERSHOOT"] != nil
            for loop in 0..<loops {
                log("KB show \(loop)")
                composerField()?.focus()
                try? await Task.sleep(for: .seconds(1.3))
                log("KB hide \(loop)")
                composerField()?.resignFirstResponder()
                if replayOvershoot {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard let view = currentTimeline() else {
                        log("FAIL no timeline")
                        exit(1)
                    }
                    view.contentOffset.y = restingRange(of: view).upperBound + view.adjustedContentInset.bottom
                    probe("overshoot")
                }
                try? await Task.sleep(for: .seconds(1.3))
                if replayOvershoot {
                    probe("hidden")
                    guard let view = currentTimeline(),
                          abs(view.contentOffset.y - restingRange(of: view).upperBound) <= 1 else {
                        log("FAIL keyboard dismissal")
                        exit(1)
                    }
                }
            }
            log("DONE")
            exit(0)
        }
        // RELAY_TIMELINE_LAB_MENU=1: with the keyboard up, the last
        // message's menu opens and closes, holding for screenshots.
        if environment["RELAY_TIMELINE_LAB_MENU"] != nil {
            controller.open(fixtures[0], loadDelay: .milliseconds(300))
            try? await Task.sleep(for: .seconds(2))
            await scrollToEnd()
            if environment["RELAY_TIMELINE_LAB_MENU_NOKB"] == nil {
                composerField()?.focus()
                try? await Task.sleep(for: .seconds(1.5))
            }
            GeometryTracker.shared.start(label: "menu", until: CACurrentMediaTime() + 6)
            log("HOLD kb")
            try? await Task.sleep(for: .seconds(0.8))
            log("MENU present \(presentLastMessageMenu())")
            try? await Task.sleep(for: .seconds(0.3))
            log("HOLD menu-early")
            try? await Task.sleep(for: .seconds(1.2))
            log("HOLD menu")
            try? await Task.sleep(for: .seconds(0.8))
            log("MENU dismiss")
            dismissMenus()
            try? await Task.sleep(for: .seconds(1.5))
            log("HOLD after")
            try? await Task.sleep(for: .seconds(0.8))
            log("DONE")
            exit(0)
        }
        // RELAY_TIMELINE_LAB_FLIGHT=<text>: types the text in the composer
        // and sends it, saving every frame of the window's lower half to
        // Documents/flight-NNN.png while it flies.
        if let text = environment["RELAY_TIMELINE_LAB_FLIGHT"] {
            controller.open(fixtures[0], loadDelay: .milliseconds(300))
            try? await Task.sleep(for: .seconds(2))
            await scrollToEnd()
            guard let editor = composerField() else {
                log("FLIGHT no-composer")
                exit(1)
            }
            editor.focus()
            try? await Task.sleep(for: .seconds(1.3))
            editor.insertText(text)
            try? await Task.sleep(for: .seconds(0.8))
            log("HOLD typed")
            try? await Task.sleep(for: .seconds(0.8))
            FrameRecorder.shared.start(frames: Int(environment["RELAY_TIMELINE_LAB_FLIGHT_FRAMES"] ?? "") ?? 50)
            try? await Task.sleep(for: .milliseconds(60))
            log("FLIGHT send")
            editor.onReturn?()
            if let mid = Double(environment["RELAY_TIMELINE_LAB_FLIGHT_MID"] ?? "") {
                try? await Task.sleep(for: .seconds(mid))
                log("HOLD mid")
            }
            try? await Task.sleep(for: .seconds(2))
            log("HOLD landed")
            try? await Task.sleep(for: .seconds(0.6))
            log("DONE")
            exit(0)
        }
        // RELAY_TIMELINE_LAB_TEXTCMP=1: for a few drafts, saves the editor
        // as drawn on screen next to the flight's two pictures of its text
        // (Documents/textcmp-<n>-{screen,rendered,drawn}.png).
        if environment["RELAY_TIMELINE_LAB_TEXTCMP"] != nil {
            controller.open(fixtures[0], loadDelay: .milliseconds(300))
            try? await Task.sleep(for: .seconds(2))
            guard let editor = composerField() else { exit(1) }
            editor.focus()
            try? await Task.sleep(for: .seconds(1.3))
            editor.tintColor = .clear
            let drafts = [
                "Heads up 👋 the build on main is green again, so we can cut the release tonight once QA signs off 🚀",
                "ok",
                "مرحبا hello 你好 — naïve café office ﬁle, ½ done, 👨‍👩‍👧 family emoji and a URL https://example.com/a/very/long/path",
                (1...14).map { "Line \($0) of a long draft that wraps and scrolls" }.joined(separator: "\n"),
            ]
            for (index, draft) in drafts.enumerated() {
                editor.selectAll(nil)
                editor.insertText(draft)
                try? await Task.sleep(for: .seconds(0.8))
                saveTextComparison(of: editor, name: "\(index)")
            }
            // At rest: the first line, cut off.
            editor.selectAll(nil)
            editor.insertText(drafts[0])
            try? await Task.sleep(for: .seconds(0.5))
            editor.resignFirstResponder()
            try? await Task.sleep(for: .seconds(1.2))
            saveTextComparison(of: editor, name: "rest")
            log("DONE")
            exit(0)
        }
        // RELAY_TIMELINE_LAB_HOLD=<s>: each chat holds still this long after
        // opening and again with the keyboard up, announced by a HOLD line,
        // so a screenshot can be taken from outside the app.
        if let hold = Double(environment["RELAY_TIMELINE_LAB_HOLD"] ?? "") {
            for fixture in fixtures {
                controller.open(fixture)
                try? await Task.sleep(for: .seconds(1.5))
                log("HOLD \(fixture.rawValue)-open")
                try? await Task.sleep(for: .seconds(hold))
                composerField()?.focus()
                try? await Task.sleep(for: .seconds(1.5))
                log("HOLD \(fixture.rawValue)-keyboard")
                try? await Task.sleep(for: .seconds(hold))
                composerField()?.resignFirstResponder()
                controller.pop()
                try? await Task.sleep(for: .seconds(1.2))
            }
            log("DONE")
            exit(0)
        }
        for cycle in 0..<cycles {
            let fixture = fixtures[cycle % fixtures.count]
            // Every other open, the messages arrive after the chat opens.
            let loadsLate = (cycle / fixtures.count) % 2 == 1
            let delay = loadsLate ? Duration.milliseconds(Int.random(in: 150...600, using: &generator)) : nil
            let label = "\(cycle) \(fixture.rawValue)\(loadsLate ? "-late" : "")"
            log("OPEN \(label)")
            GeometryTracker.shared.start(label: label, until: CACurrentMediaTime() + 2.2)
            let source = controller.open(fixture, loadDelay: delay)
            injectStalls(using: &generator)
            let opened = CACurrentMediaTime()
            for moment in [0.1, 0.3, 0.7, 1.2, 2.0] {
                await wait(until: opened + moment)
                probe("\(label) open\(moment)")
            }
            if environment["RELAY_TIMELINE_LAB_KB"] != nil {
                await exerciseKeyboard(source: source, label: label, using: &generator)
            }
            if fixture == .short || fixture == .nearlyFull {
                // A message picked from search, centred and then at the top.
                for alignsTop in [false, true] {
                    if let first = source.messages.first {
                        source.messageRevealRequest = MessageRevealRequest(messageID: first.id, alignsTop: alignsTop)
                    }
                    try? await Task.sleep(for: .seconds(1.0))
                    probe("\(label) reveal\(alignsTop ? "top" : "centre")")
                }
                await grow(source: source, label: label, using: &generator)
            }
            controller.pop()
            injectStalls(using: &generator)
            try? await Task.sleep(for: .seconds(1.1))
        }
        log("DONE")
        exit(0)
    }

    /// Keyboard up, a message each way, keyboard down, a message each way.
    private static func exerciseKeyboard(source: TimelineLabSource, label: String, using generator: inout TimelineLabRandom) async {
        guard let composer = composerField() else {
            log("PROBE \(label) no-composer")
            return
        }
        GeometryTracker.shared.start(label: label, until: CACurrentMediaTime() + 9)
        log("KB show \(label)")
        composer.focus()
        try? await Task.sleep(for: .seconds(1.2))
        probe("\(label) kbshown")
        source.receive(words: Int.random(in: 3...40, using: &generator))
        try? await Task.sleep(for: .seconds(1.0))
        probe("\(label) kbrecv")
        source.send("Lab send \(label)")
        try? await Task.sleep(for: .seconds(1.4))
        probe("\(label) kbsent")
        log("KB hide \(label)")
        composer.resignFirstResponder()
        try? await Task.sleep(for: .seconds(1.2))
        probe("\(label) kbhidden")
        source.receive(words: Int.random(in: 3...40, using: &generator))
        try? await Task.sleep(for: .seconds(1.0))
        probe("\(label) recv")
        source.send("Lab send again \(label)")
        try? await Task.sleep(for: .seconds(1.4))
        probe("\(label) sent")
    }

    /// A short chat receiving messages until it's taller than the view, then
    /// the keyboard coming up over it.
    private static func grow(source: TimelineLabSource, label: String, using generator: inout TimelineLabRandom) async {
        GeometryTracker.shared.start(label: label, until: CACurrentMediaTime() + 8)
        // Rows short enough that a timeline at its end counts as near the
        // bottom once each lands, so it follows them all.
        for step in 0..<8 {
            if step % 3 == 2 {
                source.send("Lab growing \(step)")
                try? await Task.sleep(for: .seconds(1.2))
            } else {
                source.receive(words: Int.random(in: 3...10, using: &generator))
                try? await Task.sleep(for: .seconds(0.6))
            }
            probe("\(label) grow\(step)")
        }
        try? await Task.sleep(for: .seconds(0.8))
        probe("\(label) grown")
        guard environment["RELAY_TIMELINE_LAB_KB"] != nil, let composer = composerField() else { return }
        composer.focus()
        try? await Task.sleep(for: .seconds(1.2))
        probe("\(label) grownkb")
        composer.resignFirstResponder()
        try? await Task.sleep(for: .seconds(1.2))
        probe("\(label) grownkbhidden")
    }

    private static func wait(until time: CFTimeInterval) async {
        let remaining = time - CACurrentMediaTime()
        if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
    }

    /// The simulator types with the Mac's keyboard; a phone shows its own.
    private static func useSoftwareKeyboard() {
        let selector = NSSelectorFromString("setHardwareLayout:")
        for mode in UITextInputMode.activeInputModes where mode.responds(to: selector) {
            mode.perform(selector, with: nil)
        }
    }

    /// Blocks the main thread a few times in the next 700 ms, as a busy
    /// phone does while a screen pushes or pops.
    private static func injectStalls(using generator: inout TimelineLabRandom) {
        guard let maximum = Int(environment["RELAY_TIMELINE_LAB_STALL"] ?? "") else { return }
        for _ in 0..<3 {
            let at = Double.random(in: 0...0.7, using: &generator)
            let length = Int.random(in: 20...maximum, using: &generator)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(at))
                log("STALL \(length)ms")
                usleep(useconds_t(length * 1000))
            }
        }
    }

    // MARK: - Measuring

    /// Logs the timeline's offset against the range it can rest in, how far
    /// it is from its end, and how much of the visible content has rows drawn.
    static func probe(_ label: String) {
        guard let scrollView = currentTimeline() else {
            log("PROBE \(label) no-timeline")
            return
        }
        let range = restingRange(of: scrollView)
        let offset = scrollView.contentOffset.y
        let insets = scrollView.adjustedContentInset
        let visible = scrollView.bounds.inset(by: UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0))
        // The part of the visible rect the content reaches, which rows should fill.
        let span = visible.intersection(CGRect(x: visible.minX, y: 0, width: visible.width, height: scrollView.contentSize.height))
        var intervals: [ClosedRange<CGFloat>] = []
        var hiddenLayers = 0
        collect(scrollView.layer, root: scrollView.layer, span: span, intervals: &intervals, hidden: &hiddenLayers)
        let drawn = span.isNull || span.height < 1 ? 1 : covered(intervals) / span.height
        let line = String(
            format: "PROBE %@ offset %.1f min %.1f max %.1f fromEnd %.1f over %.1f under %.1f content %.1f bounds %.1f insets %.1f/%.1f drawn %.2f hidden %d",
            label, offset, range.lowerBound, range.upperBound, range.upperBound - offset,
            offset - range.upperBound, range.lowerBound - offset, scrollView.contentSize.height,
            scrollView.bounds.height, insets.top, insets.bottom, drawn, hiddenLayers
        )
        log(line)
        if label.hasSuffix("kbshown") || label.hasSuffix("open2.0") || label.hasSuffix("grownkb"), let window = scrollView.window {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
            let name = "shot-" + label.replacing(" ", with: "_") + ".jpg"
            try? image.jpegData(compressionQuality: 0.6)?.write(to: URL.documentsDirectory.appending(path: name))
        }
    }

    /// From the top, past the bars, to the end above the composer.
    static func restingRange(of scrollView: UIScrollView) -> ClosedRange<CGFloat> {
        let insets = scrollView.adjustedContentInset
        let minimum = -insets.top
        return minimum...max(minimum, scrollView.contentSize.height + insets.bottom - scrollView.bounds.height)
    }

    /// Vertical extents of drawn layers within the span. Lazy rows SwiftUI
    /// leaves undrawn keep their layers, hidden.
    private static func collect(_ layer: CALayer, root: CALayer, span: CGRect, intervals: inout [ClosedRange<CGFloat>], hidden: inout Int) {
        let frame = layer.convert(layer.bounds, to: root)
        if layer.isHidden || layer.opacity < 0.01 {
            if frame.intersects(span) { hidden += 1 }
            return
        }
        if layer !== root, layer.contents != nil || layer is CAShapeLayer || (layer.backgroundColor?.alpha ?? 0) > 0.01 {
            let clipped = frame.intersection(span)
            // Leaves out backgrounds as wide and tall as the view.
            if !clipped.isNull, clipped.height > 0, !(frame.width >= span.width * 0.95 && frame.height >= span.height * 0.9) {
                intervals.append(clipped.minY...clipped.maxY)
            }
        }
        layer.sublayers?.forEach { collect($0, root: root, span: span, intervals: &intervals, hidden: &hidden) }
    }

    private static func covered(_ intervals: [ClosedRange<CGFloat>]) -> CGFloat {
        var total: CGFloat = 0
        var current: ClosedRange<CGFloat>?
        for interval in intervals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let open = current, interval.lowerBound <= open.upperBound + 24 {
                // Gaps between rows shorter than this count as drawn.
                current = open.lowerBound...max(open.upperBound, interval.upperBound)
            } else {
                if let open = current { total += open.upperBound - open.lowerBound }
                current = interval
            }
        }
        if let open = current { total += open.upperBound - open.lowerBound }
        return total
    }

    static func currentTimeline() -> UIScrollView? {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        var found: [UIScrollView] = []
        func walk(_ view: UIView) {
            if let scroll = view as? UIScrollView, !(view is UICollectionView), !(view is UITextView),
               String(describing: type(of: view)).contains("Hosting"), !view.isHidden,
               view.convert(view.bounds, to: window).intersects(window.bounds), view.bounds.height > 300 {
                found.append(scroll)
            }
            view.subviews.forEach(walk)
        }
        walk(window)
        return found.max { $0.bounds.height < $1.bounds.height }
    }

    private static func saveTextComparison(of editor: ComposerEditor, name: String) {
        editor.layoutIfNeeded()
        let frame = editor.convert(editor.bounds, to: nil)
        let format = UIGraphicsImageRendererFormat()
        format.scale = editor.traitCollection.displayScale
        let screen = UIGraphicsImageRenderer(bounds: editor.bounds, format: format).image { context in
            editor.layer.render(in: context.cgContext)
        }
        var start = CACurrentMediaTime()
        let rendered = editor.renderedText(in: frame)?.image
        let renderedTime = (CACurrentMediaTime() - start) * 1000
        start = CACurrentMediaTime()
        let drawn = editor.drawnText(in: frame)?.image
        log(String(format: "TEXTCMP %@ time rendered %.2fms drawn %.2fms", name, renderedTime, (CACurrentMediaTime() - start) * 1000))
        let pictures = [("screen", screen.cgImage), ("rendered", rendered), ("drawn", drawn)]
        for (kind, image) in pictures {
            guard let image else {
                log("TEXTCMP \(name) \(kind) missing")
                continue
            }
            try? UIImage(cgImage: image).pngData()?.write(to: URL.documentsDirectory.appending(path: "textcmp-\(name)-\(kind).png"))
        }
        log("TEXTCMP \(name) bounds \(editor.bounds) growing \(editor.isGrowing)")
    }

    /// Lab chats can open at their top; most modes start from the end.
    private static func scrollToEnd() async {
        guard let scrollView = currentTimeline() else { return }
        for _ in 0..<2 {
            scrollView.setContentOffset(CGPoint(x: 0, y: restingRange(of: scrollView).upperBound), animated: false)
            try? await Task.sleep(for: .seconds(0.5))
        }
    }

    /// Opens the menu of the lowest message in view, as a long press would.
    private static func presentLastMessageMenu() -> String {
        guard let scrollView = currentTimeline(), let window = scrollView.window else { return "no-timeline" }
        var anchors: [ReactionContextMenuBridge.AnchorView] = []
        func walk(_ view: UIView) {
            if let anchor = view as? ReactionContextMenuBridge.AnchorView, anchor.window != nil { anchors.append(anchor) }
            view.subviews.forEach(walk)
        }
        walk(window)
        let visible = scrollView.convert(scrollView.bounds, to: window).inset(by: UIEdgeInsets(top: 150, left: 0, bottom: 400, right: 0))
        guard let anchor = anchors
            .filter({ visible.contains(CGPoint(x: $0.convert($0.bounds, to: window).midX, y: $0.convert($0.bounds, to: window).midY)) })
            .max(by: { $0.convert($0.bounds, to: window).midY < $1.convert($1.bounds, to: window).midY }) else { return "no-anchor of \(anchors.count)" }
        var view: UIView? = anchor
        while let current = view {
            if let interaction = current.interactions.compactMap({ $0 as? UIContextMenuInteraction }).first {
                let point = anchor.convert(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: current)
                let selector = NSSelectorFromString("_presentMenuAtLocation:")
                guard interaction.responds(to: selector) else { return "no-selector" }
                typealias Present = @convention(c) (NSObject, Selector, CGPoint) -> Void
                unsafeBitCast(interaction.method(for: selector), to: Present.self)(interaction, selector, point)
                return "ok"
            }
            view = current.superview
        }
        return "no-interaction"
    }

    private static func dismissMenus() {
        guard let window = currentTimeline()?.window else { return }
        func walk(_ view: UIView) {
            for case let interaction as UIContextMenuInteraction in view.interactions { interaction.dismissMenu() }
            view.subviews.forEach(walk)
        }
        walk(window)
    }

    static func composerAnchor() -> ComposerKeyboardAnchorView? {
        guard let window = currentTimeline()?.window else { return nil }
        func find(_ view: UIView) -> ComposerKeyboardAnchorView? {
            if let anchor = view as? ComposerKeyboardAnchorView, !anchor.bounds.isEmpty { return anchor }
            for subview in view.subviews { if let found = find(subview) { return found } }
            return nil
        }
        return find(window)
    }

    static func composerField() -> ComposerEditor? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        func find(_ view: UIView) -> ComposerEditor? {
            if let text = view as? ComposerEditor, text.window != nil { return text }
            for subview in view.subviews { if let found = find(subview) { return found } }
            return nil
        }
        for window in windows { if let found = find(window) { return found } }
        return nil
    }
}

/// Logs the timeline's geometry on every frame it changes, flagging frames
/// at rest outside the range it can scroll to.
@MainActor
private final class GeometryTracker: NSObject {
    static let shared = GeometryTracker()
    private var link: CADisplayLink?
    private var until: CFTimeInterval = 0
    private var label = ""
    private var last = ""
    private weak var composer: ComposerKeyboardAnchorView?

    func start(label: String, until: CFTimeInterval) {
        self.label = label
        self.until = until
        last = ""
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        guard CACurrentMediaTime() < until else {
            link?.invalidate()
            link = nil
            return
        }
        guard let scrollView = TimelineLabProbe.currentTimeline() else { return }
        let range = TimelineLabProbe.restingRange(of: scrollView)
        let offset = scrollView.contentOffset.y
        let drawnOffset = scrollView.layer.presentation()?.bounds.origin.y ?? offset
        let x = scrollView.convert(scrollView.bounds, to: nil).minX
        let outside = scrollView.contentSize.height > 1 && !scrollView.isTracking && !scrollView.isDecelerating
            && (offset < range.lowerBound - 4 || offset > range.upperBound + 4)
        let line = String(
            format: "off %.1f drawn %.1f min %.1f max %.1f fromEnd %.1f size %.1f inset %.1f/%.1f x %.0f",
            offset, drawnOffset, range.lowerBound, range.upperBound, range.upperBound - offset,
            scrollView.contentSize.height, scrollView.adjustedContentInset.top, scrollView.adjustedContentInset.bottom, x
        )
        var gap = ""
        if composer?.window == nil { composer = TimelineLabProbe.composerAnchor() }
        if let composer,
           let presented = composer.layer.presentation(),
           let scrollPresented = scrollView.layer.presentation() {
            let composerTop = presented.convert(presented.bounds, to: nil).minY
            let contentEnd = scrollPresented.convert(CGPoint(x: 0, y: scrollView.contentSize.height), to: nil).y
            gap = String(format: " gap %.1f", composerTop - contentEnd)
        }
        if line + gap != last {
            last = line + gap
            TimelineLabProbe.log("GEO \(label) " + line + gap + (outside ? " OOR" : ""))
        }
    }
}
#endif
