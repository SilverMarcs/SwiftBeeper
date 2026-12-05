import SwiftUI

/// The footer under a thread root, like Slack's: who replied and how many
/// replies. Tapping it opens the thread; its context menu marks it as read.
struct ThreadSummaryButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ChatStore.self) private var chatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let message: Message
    let summary: ThreadSummary
    let chat: Chat

    var body: some View {
        let isUnread = chatStore.isThreadUnread(message)
        Button {
            chatStore.showThread(for: message)
        } label: {
            HStack(spacing: 6) {
                ThreadParticipantsView(participants: (summary.participants ?? []).map {
                    chatStore.displayedParticipant($0, in: chat)
                })

                Text("^[\(summary.replyCount) reply](inflect: true)")
                    .bold()
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(summary.replyCount)))
                    .foregroundStyle(.secondary)

                if isUnread {
                    // The chat list's unread dot.
                    Image(systemName: "circle.fill")
                        .imageScale(.small)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Unread")
                }

                Image(systemName: "chevron.forward")
                    .foregroundStyle(.tertiary)
                    .imageScale(.small)
            }
            .chatFont(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                if isOpenThread {
                    ChatVisualStyle.highlightFill
                        .opacity(colorScheme == .dark ? 0.14 : 0.16)
                }
            }
            .subtleBackground()
            .clipShape(.capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open Thread", systemImage: "bubble.left.and.text.bubble.right") {
                chatStore.showThread(for: message)
            }
            if isUnread {
                ThreadMarkAsReadButton(rootID: message.id, chatID: message.chatID)
            }
        }
        // Scoped to the footer, so its capsule resizes with the count while
        // the row around it stays put.
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy, value: summary.replyCount)
        .animation(.easeInOut(duration: 0.25), value: isOpenThread)
        .accessibilityAddTraits(isOpenThread ? .isSelected : [])
        .accessibilityHint("Opens the thread")
    }

    private var isOpenThread: Bool {
        chatStore.isThreadPresented
            && chatStore.activeThread?.chatID == chat.id
            && chatStore.activeThread?.rootID == message.id
    }
}
