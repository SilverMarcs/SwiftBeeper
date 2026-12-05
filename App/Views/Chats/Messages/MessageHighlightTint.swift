import SwiftUI

/// Marks bookmarked messages for their warm bubble fill. A modifier of its
/// own, so a bookmark change redraws only the rows it affects.
struct MessageHighlightTint: ViewModifier {
    /// The row's messages: a gallery folds several into one row.
    let messageIDs: [Message.ID]
    let chatID: String
    @Environment(ChatStore.self) private var chatStore

    func body(content: Content) -> some View {
        content.environment(\.isHighlightedBubble, isBookmarked)
    }

    private var isBookmarked: Bool {
        let bookmarks = chatStore.messageBookmarks
        return messageIDs.contains { bookmarks.contains($0, in: chatID) }
    }
}

extension EnvironmentValues {
    /// Whether the bubbles belong to a bookmarked message.
    @Entry var isHighlightedBubble = false
}
