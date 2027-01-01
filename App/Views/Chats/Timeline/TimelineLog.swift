import SwiftUI

/// One chat visit or thread. No observation, disk writes or formatting of
/// scroll samples while scrolling. Old callbacks keep their original log.
@MainActor
final class TimelineLog {
    private enum Event {
        case note(String)
        case scroll(ScrollGeometry, near: Bool, following: Bool, atEnd: Bool)
        case measure(String, CGRect)
    }

    private struct Entry {
        let time: TimeInterval
        let event: Event
    }

    private static let opening = 64
    private static let capacity = 512
    private let start = ProcessInfo.processInfo.systemUptime
    private var entries: [Entry] = []
    private var count = 0
    private(set) var frames: [String: CGRect] = [:]
    private var topInset: CGFloat?
    // A thread can be dismissed before the chat menu is accessible again.
    weak var thread: TimelineLog?
    #if os(iOS)
    weak var scrollView: UIScrollView?
    #else
    weak var contentView: NSView?
    #endif

    /// Process-local tags correlate scroll targets and rows without exporting IDs.
    static func tag(_ id: String?) -> String {
        guard let id else { return "-" }
        return String(UInt32(truncatingIfNeeded: id.hashValue), radix: 16)
    }

    func note(_ text: String) {
        append(.note(text))
    }

    func scroll(_ geometry: ScrollGeometry, near: Bool, following: Bool, atEnd: Bool) {
        topInset = geometry.contentInsets.top
        append(.scroll(geometry, near: near, following: following, atEnd: atEnd))
    }

    func row(_ id: String, frame: CGRect?) {
        guard let frame else {
            frames[id] = nil
            return
        }
        let previous = frames.updateValue(frame, forKey: id)
        // Converting the same row to scroll coordinates introduces tiny
        // rounding differences on every frame of a swipe.
        if previous.map({ abs($0.height - frame.height) > 0.1 }) ?? true {
            append(.measure(id, frame))
        }
        // Track the row crossing the header, even if lazy layout changes the
        // estimated offset without moving the messages on screen.
        if let top = topInset, frame.minY <= top, frame.maxY > top {
            if let previous, previous.minY <= top, previous.maxY > top { return }
            note("top row=\(Self.tag(id)) y=\(frame.minY.pt)")
        }
    }

    private var next: Int {
        Self.opening + (count - Self.opening) % (Self.capacity - Self.opening)
    }

    private func append(_ event: Event) {
        let entry = Entry(time: ProcessInfo.processInfo.systemUptime - start, event: event)
        if entries.count < Self.capacity {
            entries.append(entry)
        } else {
            entries[next] = entry
        }
        count += 1
    }

    func copy() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        #if os(iOS)
        let platform = UIDevice.current.model
        #else
        let platform = "Mac"
        #endif
        var report = "Relay \(version) (\(build)) · \(platform) · \(ProcessInfo.processInfo.operatingSystemVersionString)"
        #if targetEnvironment(simulator)
        report += " · simulator"
        #endif
        report += "\n" + timeline("Chat")
        if let thread { report += "\n\n" + thread.timeline("Thread") }
        #if os(iOS)
        UIPasteboard.general.string = report
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        #endif
    }

    private func timeline(_ title: String) -> String {
        var lines = ["\(title) timeline · ms since open · points · \(count) events"]
        func write(_ slice: ArraySlice<Entry>) {
            var previous: Event?
            for entry in slice {
                var text: String
                switch entry.event {
                case .note(let note):
                    text = note
                case .measure(let id, let frame):
                    text = "measure row=\(Self.tag(id)) y=\(frame.minY.pt) height=\(frame.height.pt)"
                case .scroll(let g, let near, let following, let atEnd):
                    // Relay tests visibleRect for proximity, but the area
                    // behind the composer can be part of that rectangle.
                    let visibleGap = g.contentSize.height - g.visibleRect.maxY
                    let end = max(0, g.contentSize.height - g.containerSize.height) - g.contentInsets.top
                    text = "scroll y=\(g.contentOffset.y.pt) toEnd=\((end - g.contentOffset.y).pt) visibleGap=\(visibleGap.pt)"
                    if case .scroll(let old, near, following, atEnd) = previous,
                       old.contentSize == g.contentSize, old.containerSize == g.containerSize,
                       old.contentInsets == g.contentInsets { break }
                    text += " content=\(g.contentSize.height.pt) view=\(g.containerSize.width.pt)x\(g.containerSize.height.pt)"
                        + " insets=\(g.contentInsets.top.pt)/\(g.contentInsets.bottom.pt)"
                        + " near=\(near) following=\(following)"
                    #if os(iOS)
                    text += " keyboardAtEnd=\(atEnd)"
                    #endif
                }
                previous = entry.event
                lines.append("\(Int(entry.time * 1000)) \(text)")
            }
        }
        if count > entries.count {
            write(entries.prefix(Self.opening))
            lines.append("… \(count - entries.count) events omitted …")
            write(entries[next...])
            write(entries[Self.opening..<next])
        } else {
            write(entries[...])
        }
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        let rows = frames.sorted { $0.value.minY < $1.value.minY }.map { id, frame in
            "\(Self.tag(id))@\(frame.minY.pt)+\(frame.height.pt)"
        }
        lines.append("\(elapsed) copy laidOut(row@y+height)=[\(rows.joined(separator: ","))]")
        lines.append(nativeSnapshot)
        return lines.joined(separator: "\n")
    }

    private var nativeSnapshot: String {
        #if os(iOS)
        if let view = scrollView {
            let inset = view.adjustedContentInset
            let end = max(-inset.top, view.contentSize.height + inset.bottom - view.bounds.height)
            return "UIKit y=\(view.contentOffset.y.pt) drawn=\((view.layer.presentation()?.bounds.minY ?? view.bounds.minY).pt)"
                + " toEnd=\((end - view.contentOffset.y).pt) content=\(view.contentSize.height.pt) bounds=\(view.bounds.height.pt)"
                + " adjustedInsets=\(inset.top.pt)/\(inset.bottom.pt) dragging=\(view.isDragging) decelerating=\(view.isDecelerating)"
        }
        #else
        if let view = contentView?.enclosingScrollView {
            let rect = view.documentVisibleRect
            let height = view.documentView?.frame.height ?? 0
            return "AppKit y=\(rect.minY.pt) toEnd=\((height - rect.maxY).pt) document=\(height.pt) bounds=\(rect.height.pt)"
        }
        #endif
        return "native scroll view unavailable"
    }
}

private extension CGFloat {
    var pt: String { String(format: "%.1f", Double(self)) }
}

#if os(macOS)
/// Resolve the enclosing scroll view only when copying, after AppKit has
/// attached the SwiftUI content to its document view.
struct TimelineLogContent: NSViewRepresentable {
    let log: TimelineLog

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        log.contentView = view
    }
}
#endif
