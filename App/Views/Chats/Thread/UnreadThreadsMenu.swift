import SwiftUI

/// A toolbar menu of the open chat's threads with replies you haven't seen.
/// Choosing one opens it; it stays listed until it's marked as read. Each
/// item shows the root wrapped onto two lines, with who wrote it and how
/// many replies it has beneath.
struct UnreadThreadsMenu: View {
    @Environment(ChatStore.self) private var chatStore

    var body: some View {
        Menu("Unread Threads", systemImage: "text.bubble") {
            ForEach(chatStore.unreadThreads) { root in
                Button {
                    chatStore.showThread(for: root)
                } label: {
                    Text(root.displayText.wrappedForMenu())
                    if let detail = detail(for: root) {
                        Text(detail)
                    }
                }
            }
        }
        .menuIndicator(.hidden)
        .accessibilityHint("Lists threads with new replies")
    }

    /// "Alex · 3 replies", leaving out whichever part is unknown.
    private func detail(for root: Message) -> String? {
        // Only AttributedString applies the inflection markup.
        let replies = root.thread.map { String(AttributedString(localized: "^[\($0.replyCount) reply](inflect: true)").characters) }
        let parts = [root.senderName, replies].compactMap(\.self).filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
