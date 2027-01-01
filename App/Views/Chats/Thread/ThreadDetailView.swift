import SwiftUI

/// The thread timeline and composer, shared by the inspector and detail column.
struct ThreadDetailView: View {
    let thread: ThreadStore

    @Environment(ChatStore.self) private var chatStore

    var body: some View {
        ChatTimelineView(source: thread, log: thread.timelineLog)
            .chatTextSize()
            #if os(iOS)
            // macOS keeps the window title for the chat.
            .navigationTitle("Thread")
            .navigationSubtitle(thread.chat.displayTitle)
            .toolbarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // A hidden inspector's content stays in the hierarchy, and
                // so would its toolbar.
                if chatStore.isThreadPresented {
                    if let root = thread.root, chatStore.isThreadUnread(root) {
                        #if os(macOS)
                        // The inspector's toolbar section starts at its leading edge.
                        ToolbarItem(placement: .primaryAction) {
                            ThreadMarkAsReadButton(rootID: thread.rootID, chatID: thread.chatID)
                        }
                        #else
                        ToolbarItem(placement: .topBarLeading) {
                            ThreadMarkAsReadButton(rootID: thread.rootID, chatID: thread.chatID)
                        }
                        #endif
                    }
                    #if os(macOS)
                    ToolbarSpacer(.flexible)
                    #endif
                    ToolbarItem(placement: .primaryAction) {
                        ThreadCloseButton(thread: thread)
                    }
                }
            }
    }
}
