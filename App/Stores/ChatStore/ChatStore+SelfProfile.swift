import Foundation

extension ChatStore {
    /// The IDs the user's own reactions and messages can carry in `chat`.
    /// A chat may list only a sample of its members, which can leave out the
    /// user, so this also includes their own profile's ID.
    func selfIDs(in chat: Chat) -> Set<String> {
        var ids = Set<String>()
        if let id = chat.participants?.items.first(where: { $0.isSelf == true })?.id { ids.insert(id) }
        if let id = currentUserProfile?.id { ids.insert(id) }
        return ids
    }

    /// A participant as a chat shows them. The user's own member event in a
    /// bridged room carries their Matrix profile, which often has no image,
    /// so their avatar there is the one the network shows, such as their
    /// Slack photo, falling back to their Matrix avatar.
    func displayedParticipant(_ participant: ChatParticipant, in chat: Chat) -> ChatParticipant {
        guard participant.isSelf == true || participant.id == currentUserProfile?.id else { return participant }
        let imageURL = [account(forAccountID: chat.accountID)?.user.imgURL, participant.imgURL, currentUserProfile?.imgURL]
            .lazy
            .compactMap { $0?.trimmed }
            .first { !$0.isEmpty }
        guard let imageURL, imageURL != participant.imgURL else { return participant }
        return ChatParticipant(
            id: participant.id,
            username: participant.username,
            fullName: participant.fullName,
            imgURL: imageURL,
            isSelf: participant.isSelf
        )
    }
}
