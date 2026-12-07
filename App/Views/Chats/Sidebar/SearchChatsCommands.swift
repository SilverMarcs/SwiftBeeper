import SwiftUI

extension FocusedValues {
    /// Shows the chat list and focuses its search field. Supplied by the
    /// signed-in split view.
    @Entry var searchChats: (() -> Void)?
}

/// Search Chats (⌘F) in the Edit menu, or from a hardware keyboard on iPad.
struct SearchChatsCommands: Commands {
    @FocusedValue(\.searchChats) private var searchChats

    var body: some Commands {
        CommandGroup(before: .textEditing) {
            Button("Search Chats") { searchChats?() }
                .keyboardShortcut("f")
                .disabled(searchChats == nil)
        }
    }
}
