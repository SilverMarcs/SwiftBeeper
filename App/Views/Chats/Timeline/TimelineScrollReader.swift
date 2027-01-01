import SwiftUI

/// iOS uses the proxy for all positioning. A second scrollPosition binding
/// can restore an old row when the keyboard changes the bottom inset.
struct TimelineScrollReader<Content: View>: View {
    let targetID: (String) -> String
    @ViewBuilder let content: (TimelineScrollProxy) -> Content
    #if os(macOS)
    @State private var position = ScrollPosition(idType: String.self)
    #else
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundSize: CGSize?
    #endif

    var body: some View {
        #if os(macOS)
        content(TimelineScrollProxy(
            scroll: { rowID, anchor in
                position.scrollTo(id: targetID(rowID), anchor: anchor)
            },
            scrollToEdge: { edge in position.scrollTo(edge: edge) }
        ))
        .scrollPosition($position)
        #else
        // iPadOS can lay out a background scene at several snapshot sizes.
        // Rewrapping the lazy stack at each size can clamp its offset into
        // older messages and trigger history loading. Keep the last visible
        // size until the scene returns to the foreground.
        let fixedSize = scenePhase == .background ? foregroundSize : nil
        ScrollViewReader(content: content)
            .frame(width: fixedSize?.width, height: fixedSize?.height)
            .onGeometryChange(for: CGSize.self, of: \.size) { size in
                guard scenePhase != .background, size.width > 0, size.height > 0 else { return }
                foregroundSize = size
            }
        #endif
    }
}

#if os(macOS)
/// The shared timeline's navigation, backed by the platform's scroll API.
struct TimelineScrollProxy {
    let scroll: (String, UnitPoint?) -> Void
    let scrollToEdge: (Edge) -> Void

    func scrollTo(_ rowID: String, anchor: UnitPoint? = nil) {
        scroll(rowID, anchor)
    }

    func scrollTo(edge: Edge) {
        scrollToEdge(edge)
    }
}
#else
typealias TimelineScrollProxy = ScrollViewProxy
#endif
