import SwiftUI

/// A person's info, laid out like a DM's chat info and acting on your DM with
/// them on the source chat's network. Reached from a group, it also offers Message.
struct ParticipantInfoView: View {
    let participant: ChatParticipant
    let sourceChat: Chat
    let onOpenChat: (Chat) -> Void
    @Environment(ChatStore.self) private var chatStore
    /// The existing DM with this person, once the local lookup finds it.
    @State private var directChat: Chat?
    @State private var lookupError: String?
    /// Whether the DM lookup has finished, found or not.
    @State private var hasLookedUp = false
    /// Message was tapped before the lookup finished; the chat opens, or the
    /// error shows, once it does.
    @State private var opensAfterLookup = false
    @State private var messageError: String?
    @State private var model = ChatInfoModel()
    /// The member event's profile, when `participant` came without a photo,
    /// as a mention of someone outside the chat's participant sample does.
    @State private var resolvedParticipant: ChatParticipant?

    var body: some View {
        let participant = resolvedParticipant.flatMap { $0.id == self.participant.id ? $0 : nil } ?? self.participant
        let isSelf = participant.isSelf == true || participant.id == chatStore.currentUserProfile?.id
        let network = chatStore.networkName(forAccountID: sourceChat.accountID)

        Form {
            Section {
                VStack(spacing: 16) {
                    ChatInfoHeader(
                        title: participant.displayName,
                        subtitle: ChatInfoSubtitle.participant(participant, network: network)
                    ) {
                        ProfileAvatarView(
                            participant: chatStore.displayedParticipant(participant, in: sourceChat),
                            dimension: 96,
                            allowsFullscreen: true
                        )
                    }

                    if !isSelf {
                        ChatInfoActions(
                            chat: directChat,
                            onMessage: sourceChat.isGroupChat ? openDirectChat : nil,
                            onChatUpdated: refreshDirectChat
                        )
                    }
                }
                // Keeps the tiles clear of the section's rounded clip.
                .padding(.bottom, 8)
                .listRowBackground(Color.clear)
                .listRowInsets(.init())
            }

            if !isSelf {
                ChatInfoCommonGroupsSection(groups: model.commonGroups, onOpenChat: onOpenChat)
            }
        }
        .formStyle(.grouped)
        .infoScreenChrome(title: "Contact Info")
        .task(id: participant.id) {
            await resolveParticipant()
        }
        .task(id: participant.id) {
            guard !isSelf else { return }
            await lookUpDirectChat()
        }
        .task(id: participant.id) {
            guard !isSelf else { return }
            await model.loadCommonGroups(participantID: participant.id, sourceChatID: sourceChat.id)
        }
        .alert("Could Not Open Chat", isPresented: Binding(
            get: { messageError != nil },
            set: { if !$0 { messageError = nil } }
        )) {
            Button("OK", role: .cancel) { messageError = nil }
        } message: {
            Text(messageError ?? "")
        }
    }

    private func openDirectChat() {
        guard hasLookedUp else {
            opensAfterLookup = true
            return
        }
        if let directChat {
            onOpenChat(directChat)
        } else {
            messageError = lookupError ?? "No existing direct chat with this participant was found on this network."
        }
    }

    private func resolveParticipant() async {
        guard participant.imgURL?.isEmpty != false,
              let resolved = try? await APIClient.getChatParticipant(chatID: sourceChat.id, userID: participant.id),
              !Task.isCancelled else { return }
        resolvedParticipant = resolved
    }

    private func lookUpDirectChat() async {
        hasLookedUp = false
        let session = chatStore.session
        do {
            let chat = try await APIClient.findDirectChat(participantID: participant.id, sourceChatID: sourceChat.id)
            guard !Task.isCancelled, chatStore.session == session else { return }
            directChat = chat
        } catch {
            guard !Task.isCancelled, chatStore.session == session else { return }
            if !chatStore.isCancellationLikeError(error) {
                lookupError = error.localizedDescription
            }
        }
        hasLookedUp = true
        if opensAfterLookup {
            opensAfterLookup = false
            openDirectChat()
        }
    }

    /// Re-reads the DM so the buttons reflect an action, even when the DM
    /// isn't in the loaded sidebar.
    private func refreshDirectChat() async {
        guard let chatID = directChat?.id,
              let chat = try? await APIClient.getChat(chatID: chatID) else { return }
        directChat = chat
    }
}
