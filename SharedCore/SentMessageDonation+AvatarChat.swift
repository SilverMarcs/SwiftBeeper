import Foundation

extension SentMessageDonation {
    /// Donates a message sent to a chat, from the app, the share sheet or
    /// Forward. Runs while the store is open, since the avatar comes from its
    /// cache.
    static func donate(_ chat: some AvatarChat) async {
        await donate(
            chatID: chat.id,
            title: chat.displayTitle,
            isGroup: chat.isGroupChat,
            photo: chat.avatarURL,
            recipients: chat.otherParticipants.map { (id: $0.id, name: $0.displayName) }
        )
    }
}
