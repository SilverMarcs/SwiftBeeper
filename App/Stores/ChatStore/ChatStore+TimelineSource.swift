import Foundation

/// The open chat's main timeline.
extension ChatStore: TimelineSource {
    var timelineChat: Chat? { selectedChat }

    var composerTarget: ComposerTarget? {
        selectedChatID.map { ComposerTarget(chatID: $0) }
    }

    var firstUnreadMessageID: Message.ID? {
        selectedChat.flatMap { TimelineEntry.firstUnreadMessageID(in: timelineMessages, chat: $0) }
    }

    var isLoadingTimeline: Bool { isLoadingMessages }
    var isLoadingOlderTimeline: Bool { isLoadingOlderMessages || isLoadingServerHistory }
    var timelineError: String? { messagesError }

    func loadTimeline() async {
        await loadMessages()
    }

    func loadOlderTimeline() async {
        await loadOlderMessages()
    }

    var hasMoreNewerTimeline: Bool { hasMoreNewerMessages }

    func loadNewerTimeline() async {
        await loadNewerMessages()
    }

    func showLatestTimeline() {
        showLatestMessages()
    }

    func finishMessageReveal(_ request: MessageRevealRequest, reached: Bool) {
        guard messageRevealRequest?.id == request.id else { return }
        messageRevealRequest = nil
        if request.isMention {
            if reached {
                mentionNavigation.didReveal(request.messageID)
            } else {
                mentionNavigation.failedToReveal(request.messageID, error: "Couldn’t reach this mention. Tap to try again.")
            }
        }
    }
}
