import SwiftUI

/// Marks a highlighted message's bubbles for their warm fill: a bookmarked
/// message, or the root of the thread open in the inspector. A modifier of
/// its own, so a bookmark or thread change redraws only the rows it affects
/// rather than every row reading them.
struct MessageHighlightTint: ViewModifier {
    /// The row's messages: a gallery folds several into one row.
    let messageIDs: [Message.ID]
    let chatID: String
    /// Off inside the thread itself, where its root needs no pointing out.
    let highlightsOpenThread: Bool
    @Environment(ChatStore.self) private var chatStore

    func body(content: Content) -> some View {
        content.environment(\.isHighlightedBubble, isBookmarked || isOpenThreadRoot)
    }

    private var isBookmarked: Bool {
        let bookmarks = chatStore.messageBookmarks
        return messageIDs.contains { bookmarks.contains($0, in: chatID) }
    }

    private var isOpenThreadRoot: Bool {
        guard highlightsOpenThread, chatStore.isThreadPresented,
              let thread = chatStore.activeThread, thread.chatID == chatID else { return false }
        return messageIDs.contains(thread.rootID)
    }
}

extension EnvironmentValues {
    /// Whether the bubbles belong to a bookmarked message or the open thread's root.
    @Entry var isHighlightedBubble = false
}
