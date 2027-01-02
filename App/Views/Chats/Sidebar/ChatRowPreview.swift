import SwiftUI

/// Drafts stay visible even in the open chat. Otherwise typing temporarily
/// replaces the last message. All three reserve the same row height.
struct ChatRowPreview: View {
    @Environment(ChatStore.self) private var chatStore
    @Environment(InputManager.self) private var inputManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: Chat

    var body: some View {
        let draft = inputManager.draftPreview(forChatID: chat.id)
        let typing = draft == nil ? chatStore.chatListTyping.state(for: chat.id) : nil
        let typingText = typing?.previewText(isSingleChat: chat.isSingleChat)
        // Overlaid rather than stacked, so a crossfade never lays both out
        // side by side.
        ZStack(alignment: .topLeading) {
            if let draft {
                ChatRowDraftText(draft: draft)
                    .transition(.opacity)
            } else if let typing, typingText != nil {
                ChatRowTypingIndicator(typing: typing, chat: chat)
                    .transition(.opacity)
            } else if let previewText = chat.previewText {
                ChatRowPreviewText(chat: chat, previewText: previewText)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: typingText)
    }
}
