import SwiftUI

/// A toolbar menu of the open chat's threads with replies you haven't seen.
/// Choosing one opens it; it stays listed until it's marked as read. Each
/// item shows the root's first line without Markdown, wrapped onto two lines,
/// with who wrote it and how many replies it has beneath.
struct UnreadThreadsMenu: View {
    @Environment(ChatStore.self) private var chatStore

    var body: some View {
        Menu("Unread Threads", systemImage: "text.bubble") {
            ForEach(chatStore.unreadThreads) { root in
                Button {
                    chatStore.showThread(for: root)
                } label: {
                    Text(preview(for: root))
                    if let detail = detail(for: root) {
                        Text(detail)
                    }
                }
            }

            Divider()

            Button("Mark All as Read", systemImage: "envelope.open") {
                chatStore.markAllUnreadThreadsAsRead()
            }
        }
        .menuIndicator(.hidden)
        .accessibilityHint("Lists threads with new replies")
    }

    private func preview(for root: Message) -> String {
        let firstLine = String(root.displayText.prefix { !$0.isNewline })
        return String(firstLine.previewAttributed.characters).wrappedForMenu()
    }

    /// "Alex · 3 replies", leaving out whichever part is unknown.
    private func detail(for root: Message) -> String? {
        // Only AttributedString applies the inflection markup.
        let replies = root.thread.map { String(AttributedString(localized: "^[\($0.replyCount) reply](inflect: true)").characters) }
        let parts = [root.senderName, replies].compactMap(\.self).filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
