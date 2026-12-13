import Foundation

/// Message actions: optimistic sends through the outbox, edit rules,
/// reactions, and deletion. Drafts, replies, and edits in progress belong to
/// each conversation's `Composer`.
extension ChatStore {
    /// The open chat's optimistic rows for its main timeline.
    var timelineOutgoingMessages: [OutgoingMessage] {
        (selectedChatID.flatMap { outgoingMessagesByChatID[$0] } ?? []).filter(\.showsInMainTimeline)
    }

    // MARK: - Outbox

    /// Adds a message to the outbox synchronously so the timeline can display it
    /// before any upload or Matrix request begins.
    @discardableResult
    func sendMessage(
        text: String,
        mentions: [ComposerMention] = [],
        attachments: [PendingAttachment],
        to target: ComposerTarget,
        replyingTo replyToMessageID: String? = nil,
        alsoSendToChat: Bool = false
    ) -> OutgoingMessage? {
        let trimmedText = text.trimmed
        guard !trimmedText.isEmpty || !attachments.isEmpty else { return nil }

        let outgoing = OutgoingMessage(
            chatID: target.chatID,
            text: trimmedText,
            mentions: mentions,
            attachments: attachments,
            replyToMessageID: replyToMessageID,
            threadRootID: target.threadRootID,
            alsoSendToChat: target.isThread && alsoSendToChat
        )
        // Sending from an older stretch of the conversation returns to the
        // newest, where the message appears.
        if !target.isThread, target.chatID == selectedChatID { showLatestMessages() }
        outgoingMessagesByChatID[target.chatID, default: []].append(outgoing)
        if target.isThread {
            activeThread?.error = nil
        } else {
            messagesError = nil
        }
        startSending(outgoing)
        return outgoing
    }

    func retrySending(_ messageID: OutgoingMessage.ID) {
        guard let outgoing = outgoingMessage(withID: messageID),
              case .failed = outgoing.state else { return }

        updateOutgoingMessage(messageID) { message in
            message.state = .sending
            message.pendingMessageIDs = []
            message.confirmedMessageIDs = []
            message.sendsTextSeparately = false
        }
        startSending(outgoing)
    }

    /// Assigns each canonical message to at most one optimistic row. Transaction
    /// IDs are preferred; content matching covers an event that lands before
    /// the send call returns its transaction ID.
    func reconcileOutgoingMessages(with incoming: [Message], chatID: String) {
        guard var outgoing = outgoingMessagesByChatID[chatID], !outgoing.isEmpty else { return }
        var changed = false

        for message in incoming where message.isSender {
            guard let index = outgoing.firstIndex(where: {
                !$0.confirmedMessageIDs.contains(message.id) && $0.matchesConfirmedMessage(message)
            }) else { continue }

            changed = true
            outgoing[index].confirmedMessageIDs.insert(message.id)
            #if os(iOS)
            notificationService.messageSounds.sent(message)
            #endif
            onOutgoingMessageConfirmed?(outgoing[index].id, message)
            if outgoing[index].confirmedMessageIDs.count >= outgoing[index].expectedConfirmationCount {
                outgoing.remove(at: index)
            }
        }

        // Most incoming batches confirm nothing; writing anyway would
        // re-render the timeline, which reads the outbox.
        guard changed else { return }
        outgoingMessagesByChatID[chatID] = outgoing.isEmpty ? nil : outgoing
    }

    private func startSending(_ outgoing: OutgoingMessage) {
        outgoingSendTasks[outgoing.id]?.cancel()
        outgoingSendTasks[outgoing.id] = Task { [weak self] in
            // Holding the store for the whole send, image preparation and
            // the gaps between its commands included, lets leaving the app
            // mid-send wait for all of it.
            await MatrixRuntime.shared.hold()
            await self?.transmit(outgoing)
            await MatrixRuntime.shared.release()
        }
    }

    /// Sends one Matrix message per attachment, or one for text alone. The
    /// text and reply ride on the first, as a caption, the way WhatsApp and
    /// Telegram send an album. Where the network takes no captions, as on
    /// Instagram, the text follows the attachments as its own message, the
    /// order Meta's apps use.
    private func transmit(_ outgoing: OutgoingMessage) async {
        defer { outgoingSendTasks[outgoing.id] = nil }
        let attachments: [PendingAttachment?] = outgoing.attachments.isEmpty ? [nil] : outgoing.attachments
        do {
            var sendsTextSeparately = false
            for (index, attachment) in attachments.enumerated() {
                let isFirst = index == 0
                let attachmentInput = try await uploadAttachment(attachment, for: outgoing.id)
                let response = try await APIClient.sendMessage(
                    chatID: outgoing.chatID,
                    text: isFirst && !outgoing.text.isEmpty ? outgoing.text : nil,
                    replyToMessageID: isFirst ? outgoing.replyToMessageID : nil,
                    // Every part of a thread reply stays in the thread.
                    threadRootID: outgoing.threadRootID,
                    alsoSendToChat: outgoing.alsoSendToChat,
                    attachment: attachmentInput,
                    mentions: isFirst ? outgoing.mentions : []
                )
                if response.captionRejected == true {
                    sendsTextSeparately = true
                    updateOutgoingMessage(outgoing.id) { $0.sendsTextSeparately = true }
                }
                recordPendingMessageID(response.pendingMessageID, for: outgoing.id)
            }
            if sendsTextSeparately {
                let response = try await APIClient.sendMessage(
                    chatID: outgoing.chatID,
                    text: outgoing.text,
                    threadRootID: outgoing.threadRootID,
                    alsoSendToChat: outgoing.alsoSendToChat,
                    mentions: outgoing.mentions
                )
                recordPendingMessageID(response.pendingMessageID, for: outgoing.id)
            }
            donateSentMessage(to: outgoing.chatID)
        } catch {
            guard !isCancellationLikeError(error) else { return }
            updateOutgoingMessage(outgoing.id) { message in
                message.state = .failed(error.localizedDescription)
            }
        }
    }

    private func uploadAttachment(
        _ attachment: PendingAttachment?,
        for outgoingMessageID: OutgoingMessage.ID
    ) async throws -> MessageAttachmentInput? {
        guard let attachment else { return nil }
        return try await AttachmentUploader.upload(attachment) { prepared in
            // Preparation can rename or convert the file; the echo carries
            // the prepared name and type, so keep them for matching.
            updateOutgoingMessage(outgoingMessageID) { message in
                message.uploadFileNameByAttachmentID[attachment.id] = prepared.fileName
                message.uploadMimeTypeByAttachmentID[attachment.id] = prepared.mimeType
            }
        }
    }

    private func outgoingMessage(withID messageID: OutgoingMessage.ID) -> OutgoingMessage? {
        outgoingMessagesByChatID.values.lazy.flatMap { $0 }.first { $0.id == messageID }
    }

    private func updateOutgoingMessage(
        _ messageID: OutgoingMessage.ID,
        update: (inout OutgoingMessage) -> Void
    ) {
        guard let chatID = outgoingMessage(withID: messageID)?.chatID,
              var messages = outgoingMessagesByChatID[chatID],
              let index = messages.firstIndex(where: { $0.id == messageID }) else { return }

        update(&messages[index])
        outgoingMessagesByChatID[chatID] = messages
    }

    private func recordPendingMessageID(_ pendingMessageID: String, for messageID: OutgoingMessage.ID) {
        guard !pendingMessageID.isEmpty, let chatID = outgoingMessage(withID: messageID)?.chatID else { return }
        updateOutgoingMessage(messageID) { message in
            message.pendingMessageIDs.insert(pendingMessageID)
        }
        // The echo can land before the send call returns its transaction ID.
        var loaded = chatID == selectedChatID ? messages : []
        if let activeThread, activeThread.chatID == chatID { loaded += activeThread.replies }
        reconcileOutgoingMessages(with: loaded.filter { $0.transactionID == pendingMessageID }, chatID: chatID)
    }

    // MARK: - Edits

    /// Own messages are editable for as long as the chat's bridge accepts
    /// edits, which differs by network and sometimes by chat.
    func canEdit(_ message: Message, in chat: Chat) -> Bool {
        guard !message.isDeletedMessage, message.isSender, message.poll == nil, chat.noMessageEdits != true else { return false }
        guard let maxAge = chat.messageEditMaxAge else { return true }
        return Date.now.timeIntervalSince(message.timestamp) <= maxAge
    }

    /// Whether replying opens the message's thread instead of quoting it.
    func repliesInThreads(in chat: Chat) -> Bool {
        capabilities(of: chat)?.threads == true
    }

    func supportsThreadBroadcasts(in chat: Chat) -> Bool {
        capabilities(of: chat)?.threadBroadcasts == true
    }

    private func capabilities(of chat: Chat) -> AccountCapabilities? {
        guard let accountID = chat.accountID else { return nil }
        return connectedAccounts.first { $0.accountID == accountID }?.capabilities
    }

    // MARK: - Reactions, votes and deletion

    func addReaction(to messageID: String, in chatID: String, reactionKey: String, shortcode: String? = nil) async {
        do {
            try await APIClient.addReaction(chatID: chatID, messageID: messageID, reactionKey: reactionKey, shortcode: shortcode)
        } catch {
            handleMessageError(error)
        }
    }

    func removeReaction(from messageID: String, in chatID: String, reactionKey: String) async {
        do {
            try await APIClient.removeReaction(chatID: chatID, messageID: messageID, reactionKey: reactionKey)
        } catch {
            handleMessageError(error)
        }
    }

    /// Replaces the user's vote on a poll; no answers withdraws it. Returns
    /// whether the vote was sent.
    @discardableResult
    func votePoll(_ messageID: String, in chatID: String, answerIDs: [String]) async -> Bool {
        do {
            try await APIClient.votePoll(chatID: chatID, messageID: messageID, answerIDs: answerIDs)
            return true
        } catch {
            handleMessageError(error)
            return false
        }
    }

    func deleteMessage(_ messageID: String, in chatID: String) async {
        do {
            try await APIClient.deleteMessage(chatID: chatID, messageID: messageID)
        } catch {
            handleMessageError(error)
        }
    }
}
