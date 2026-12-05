import SwiftUI

/// Presents the open thread in an inspector on the whole split view, so it
/// takes a full-height trailing column on macOS and landscape iPad. Portrait
/// iPad uses the detail column instead. Compact widths show a sheet. The
/// thread outlives its presentation, keeping its content while hidden.
private struct ThreadPresentation: ViewModifier {
    let usesDetailColumn: Bool

    @Environment(ChatStore.self) private var chatStore

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: Binding(
                get: { !usesDetailColumn && chatStore.isThreadPresented },
                set: { if !usesDetailColumn { chatStore.isThreadPresented = $0 } }
            )) {
                if !usesDetailColumn, let thread = chatStore.activeThread {
                    Group {
                        #if os(iOS)
                        // Its own stack gives the inspector a title bar.
                        NavigationStack {
                            ThreadDetailView(thread: thread)
                        }
                        #else
                        ThreadDetailView(thread: thread)
                        #endif
                    }
                    #if os(macOS)
                    // The window's minimum leaves room for the widest.
                    .inspectorColumnWidth(
                        min: MainWindowLayout.threadInspectorMinimumWidth,
                        ideal: MainWindowLayout.threadInspectorIdealWidth,
                        max: MainWindowLayout.threadInspectorMaximumWidth
                    )
                    #else
                    .inspectorColumnWidth(min: 300, ideal: 380, max: 560)
                    #endif
                }
            }
    }
}

extension View {
    /// Shows the open thread beside the chat unless the detail column hosts it.
    func presentsThreads(usesDetailColumn: Bool = false) -> some View {
        modifier(ThreadPresentation(usesDetailColumn: usesDetailColumn))
    }
}
