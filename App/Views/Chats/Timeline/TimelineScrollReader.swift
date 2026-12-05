import SwiftUI

/// Anchors the reader to a row as messages rewrap during resizing and rotation.
/// iOS retains its scroll proxy for timeline navigation and history loading.
struct TimelineScrollReader<Content: View>: View {
    let viewportID: String
    let targetID: (String) -> String
    @ViewBuilder let content: (TimelineScrollProxy) -> Content
    #if os(macOS)
    @State private var position = ScrollPosition(idType: String.self)
    #else
    @State private var positionID: String?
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
        ScrollViewReader(content: content)
            .scrollPosition(id: $positionID)
            .onChange(of: viewportID) { positionID = nil }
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
