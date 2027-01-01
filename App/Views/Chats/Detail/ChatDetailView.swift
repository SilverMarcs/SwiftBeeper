import SwiftUI

/// Owns chat navigation independently of the timeline viewport.
struct ChatDetailView: View {
    /// Keep the info sheet tied to this detail's navigation identity.
    let chatID: String?

    @Environment(ChatStore.self) private var chatStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(InputManager.self) private var input
    @State private var showingChatInfo = false
    @State private var pendingDirectChat: Chat?

    #if os(iOS)
    private enum ChatInfoSource { case avatar, name }
    @Namespace private var chatInfoTransition
    @State private var chatInfoSource: ChatInfoSource = .avatar
    #endif

    var body: some View {
        let selectedChat = chatStore.selectedChat
        ChatTimelineView(source: chatStore, log: chatStore.timelineLog)
            .chatTextSize()
            #if os(macOS)
            .navigationTitle("")
            #endif
            // The chat list uses a large title, which a pushed chat otherwise
            // starts with. Its bar then collapses to inline right after the
            // timeline's bottom-anchored first layout, and the scroll view
            // keeps its offset from the top, leaving the newest message 52pt
            // above the composer until the next touch.
            .toolbarTitleDisplayMode(.inline)
            // Messages' header: the avatar centred in the bar, the name in a
            // capsule just below it. A safe-area bar, unlike an inset, extends
            // the scroll edge effect down behind the capsule.
            .safeAreaBar(edge: .top, spacing: 0) {
                if let selectedChat {
                    ChatHeaderNameButton(title: selectedChat.displayTitle) {
                        #if os(iOS)
                        chatInfoSource = .name
                        #endif
                        showingChatInfo = true
                    }
                    #if os(iOS)
                    .matchedTransitionSource(id: ChatInfoSource.name, in: chatInfoTransition)
                    #endif
                    .padding(.horizontal)
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            #if os(macOS)
            // With the window toolbar's background showing, AppKit draws its
            // own frosted edge effect under the toolbar, with a hairline
            // below the capsule, whatever style is asked for. Hiding it
            // leaves the soft fade.
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            #endif
            .toolbar {
                // A collapsed split view has its own back button to the list.
                if isMacOrPad, horizontalSizeClass != .compact {
                    ToolbarItem(placement: .navigation) {
                        ChatHistoryNavigationButtons()
                    }
                }

                if let selectedChat {
                    ToolbarItem(placement: .principal) {
                        ChatHeaderAvatarButton(chat: selectedChat) {
                            #if os(iOS)
                            chatInfoSource = .avatar
                            #endif
                            showingChatInfo = true
                        }
                        #if os(iOS)
                        .matchedTransitionSource(id: ChatInfoSource.avatar, in: chatInfoTransition)
                        #endif
                    }
                    .sharedBackgroundVisibility(.hidden)

                    if !chatStore.unreadThreads.isEmpty {
                        ToolbarItem(placement: .primaryAction) {
                            UnreadThreadsMenu()
                        }
                    }

                    ToolbarItem(placement: .primaryAction) {
                        ChatActionsToolbarButton(chat: selectedChat, log: chatStore.timelineLog)
                    }
                }
            }
            .sheet(isPresented: $showingChatInfo, onDismiss: openPendingDirectChat) {
                if let selectedChat {
                    ChatInfoView(chat: selectedChat) { chat in
                        pendingDirectChat = chat
                    }
                    #if os(iOS)
                    .navigationTransition(.zoom(sourceID: chatInfoSource, in: chatInfoTransition))
                    #endif
                }
            }
            .onDisappear {
                input.sendAnimator.cancelAll()
            }
            .onChange(of: chatID) { _, newValue in
                input.sendAnimator.cancelAll()
                // An archived or deleted chat closes; don't leave its info open.
                if newValue == nil { showingChatInfo = false }
            }
    }

    /// Opens a member's DM once the info sheet has finished dismissing.
    private func openPendingDirectChat() {
        guard let chat = pendingDirectChat else { return }
        pendingDirectChat = nil
        chatStore.openChat(chat)
    }
}
