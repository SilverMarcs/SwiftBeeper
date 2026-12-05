import SwiftUI

/// The one details screen for a chat. A DM leads with the other person; a group
/// leads with the group and lists its members. Both continue with shared
/// media, a DM with the groups you share with the person, and end with
/// leaving or deleting the chat.
struct ChatInfoView: View {
    let chat: Chat
    let onOpenChat: (Chat) -> Void
    @Environment(ChatStore.self) private var chatStore
    @Environment(\.dismiss) private var dismiss
    /// A fetch with more participants, when the passed chat holds only a preview.
    @State private var detailedParticipants: ChatParticipants?
    @State private var model = ChatInfoModel()

    private static let participantPreviewLimit = 15

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 16) {
                        ChatInfoHeader(
                            title: chat.displayTitle,
                            subtitle: ChatInfoSubtitle.chat(chat, network: chatStore.networkName(forAccountID: chat.accountID))
                        ) {
                            ChatAvatarView(chat: chat, dimension: 96, allowsFullscreen: true)
                        }

                        ChatInfoActions(chat: chat)
                    }
                    // Keeps the tiles clear of the section's rounded clip.
                    .padding(.bottom, 8)
                    .listRowBackground(Color.clear)
                    .listRowInsets(.init())
                }

                ChatInfoMediaSection(chatID: chat.id, info: model.info)

                if chat.isGroupChat, let participants = detailedParticipants ?? chat.participants {
                    ChatInfoMembersSection(chat: chat, participants: participants, previewLimit: Self.participantPreviewLimit)
                }

                if !chat.isGroupChat {
                    ChatInfoCommonGroupsSection(groups: model.commonGroups, onOpenChat: openChat)
                }

                ChatInfoRemovalSection(chat: chat, canDeleteChat: model.info?.canDeleteChat == true) {
                    dismiss()
                }
            }
            .formStyle(.grouped)
            // The header already names the chat, so the bar shows only its buttons.
            .infoScreenChrome(title: "Chat Info")
            .navigationDestination(for: ChatInfoDestination.self) { destination in
                switch destination {
                case .participant(let participant):
                    ParticipantInfoView(participant: participant, sourceChat: chat, onOpenChat: openChat)
                case .media(let kind):
                    ChatMediaBrowserView(chatID: chat.id, kind: kind)
                case .bookmarks:
                    ChatBookmarksView(chat: chat, onOpen: openBookmark)
                }
            }
            .toolbar {
                InfoSheetCloseButton { dismiss() }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 520)
        #endif
        .task(id: chat.id) {
            await model.loadInfo(chatID: chat.id)
        }
        .task(id: chat.id) {
            guard !chat.isGroupChat, let otherParticipant = chat.otherParticipant else { return }
            await model.loadCommonGroups(participantID: otherParticipant.id, sourceChatID: chat.id)
        }
        .task(id: chat.id) {
            guard chat.isGroupChat, chat.participants?.hasMore == true else { return }
            let detail = try? await APIClient.getChat(chatID: chat.id, maxParticipantCount: Self.participantPreviewLimit)
            detailedParticipants = detail?.participants
        }
    }

    private func openChat(_ chat: Chat) {
        onOpenChat(chat)
        dismiss()
    }

    /// Closes chat info to show a bookmarked message in the timeline below.
    private func openBookmark(_ message: Message) {
        dismiss()
        Task { await chatStore.revealMessage(message) }
    }
}
