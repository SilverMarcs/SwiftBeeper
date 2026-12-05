import Foundation

/// The open chat's timeline. Only the open chat keeps messages in memory;
/// background chats read theirs from the database when opened.
extension ChatStore {
    /// The open timeline without server echoes that an outgoing row still shows.
    var timelineMessages: [Message] {
        let shownByOutgoingRows = Set(timelineOutgoingMessages.flatMap(\.confirmedMessageIDs))
        guard !shownByOutgoingRows.isEmpty else { return messages }
        return messages.filter { !shownByOutgoingRows.contains($0.id) }
    }

    /// Whether to offer server history: local pages are exhausted and the
    /// server has not reported the start of the chat.
    var canLoadServerHistory: Bool {
        hasLoadedTimeline && !hasMoreOlderMessages && hasMoreServerHistory
    }

    /// Loads the newest page normally. On opening, reveal the unread
    /// boundary only when that page contains it.
    /// Steady-state changes arrive as events.
    func loadMessages() async {
        guard let chatID = selectedChatID else { return }

        let generation = timelineGeneration
        isLoadingMessages = true
        defer { if generation == timelineGeneration { isLoadingMessages = false } }

        do {
            let positionsAtUnread = shouldPositionAtUnread && !hasLoadedTimeline
            let response = try await APIClient.listMessages(chatID: chatID)
            guard generation == timelineGeneration else { return }

            messagesError = nil
            let receipts = response.readReceipts ?? []
            if readReceipts != receipts { readReceipts = receipts }
            // Resolve old quotes before the rows render, so they never flash
            // a placeholder. The lookup is local and takes milliseconds.
            await loadQuotedMessages(for: response.items)
            guard generation == timelineGeneration else { return }
            reconcileOutgoingMessages(with: response.items, chatID: chatID)
            upsertMessages(messagesInLoadedWindow(response.items))
            if positionsAtUnread {
                shouldPositionAtUnread = false
                if timelineOutgoingMessages.isEmpty,
                   let unread = Self.openingUnreadMessage(in: messages, hasOlderPage: response.hasMore) {
                    messageRevealRequest = MessageRevealRequest(messageID: unread.id, alignsTop: true)
                } else if !messages.contains(where: { $0.isUnread == true }) {
                    openNewestUnreadThread(chatID: chatID)
                }
            }
            hasLoadedTimeline = true
            hasMoreServerHistory = response.hasServerHistory
            if olderMessagesCursor == nil {
                olderMessagesCursor = response.oldestCursor
                hasMoreOlderMessages = response.hasMore
            }
            if !positionsAtUnread { mentionNavigation.refresh() }
        } catch {
            guard generation == timelineGeneration else { return }
            handleMessageError(error)
        }
    }

    /// An incoming read row before an unread row proves that the boundary is
    /// in this page. Otherwise retain the normal latest-message position.
    private static func openingUnreadMessage(in messages: [Message], hasOlderPage: Bool) -> Message? {
        guard let index = messages.firstIndex(where: { $0.isUnread == true }) else { return nil }
        let containsBoundary = messages[..<index].contains { !$0.isSender && $0.isUnread != true }
        return !hasOlderPage || containsBoundary ? messages[index] : nil
    }

    func loadOlderMessages() async {
        guard let chatID = selectedChatID, hasLoadedTimeline, hasMoreOlderMessages,
              !isLoadingOlderMessages, var cursor = olderMessagesCursor else { return }

        let generation = timelineGeneration
        isLoadingOlderMessages = true
        defer { if generation == timelineGeneration { isLoadingOlderMessages = false } }

        do {
            repeat {
                let response = try await APIClient.listMessages(chatID: chatID, cursor: cursor)
                guard generation == timelineGeneration else { return }

                await loadQuotedMessages(for: response.items)
                guard generation == timelineGeneration else { return }
                let countBefore = messages.count
                upsertMessages(response.items)
                hasMoreOlderMessages = response.hasMore && response.oldestCursor != cursor
                hasMoreServerHistory = response.hasServerHistory
                olderMessagesCursor = response.oldestCursor
                // A local page can contain only hidden events. Continue until a
                // visible row or the database boundary, without a retry button.
                guard messages.count == countBefore, hasMoreOlderMessages,
                      let next = response.oldestCursor else { return }
                cursor = next
            } while true
        } catch {
            guard generation == timelineGeneration else { return }
            handleMessageError(error)
        }
    }

    /// Fetches one page of older history from the server into the local
    /// database, then shows it through local paging. This is the only path
    /// from the timeline to the network, and runs only on an explicit request.
    func loadServerHistory() async {
        guard let chatID = selectedChatID, canLoadServerHistory,
              !isLoadingOlderMessages, !isLoadingServerHistory else { return }

        let generation = timelineGeneration
        isLoadingServerHistory = true
        defer { if generation == timelineGeneration { isLoadingServerHistory = false } }

        do {
            let response = try await APIClient.loadServerHistory(chatID: chatID)
            guard generation == timelineGeneration else { return }

            messagesError = nil
            hasMoreServerHistory = response.hasMore
            // The fetched rows sit before the local cursor.
            hasMoreOlderMessages = true
        } catch {
            guard generation == timelineGeneration else { return }
            handleMessageError(error)
            return
        }
        await loadOlderMessages()
    }

    /// Inserts or replaces messages by ID. Every copy the core sends is
    /// complete, so the newest one wins outright.
    func upsertMessages(_ incoming: [Message]) {
        handoffTyping(to: incoming)
        // Replace or insert each message in the sorted timeline, rather than
        // re-sorting everything loaded for every reaction or edit. Database
        // reloads often equal the event-applied state; those write nothing.
        var updated = messages
        var changed = false
        for message in incoming {
            // A write to the set re-renders every video bubble that reads it.
            if !message.hasUnresolvedReel, failedMediaIDs.contains(message.id) {
                failedMediaIDs.remove(message.id)
            }
            if let index = updated.firstIndex(where: { $0.id == message.id }) {
                guard updated[index] != message else { continue }
                changed = true
                if updated[index].numericSortKey == message.numericSortKey {
                    updated[index] = message
                    continue
                }
                updated.remove(at: index)
            }
            changed = true
            updated.insert(message, at: Self.sortedInsertionIndex(of: message, in: updated))
        }
        if changed { messages = updated }
    }

    /// Where `message` goes in a timeline sorted by sort key, then ID.
    private static func sortedInsertionIndex(of message: Message, in messages: [Message]) -> Int {
        let key = (message.numericSortKey, message.id)
        var low = 0, high = messages.count
        while low < high {
            let mid = (low + high) / 2
            if (messages[mid].numericSortKey, messages[mid].id) < key {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    /// Clears the timeline and composer state for a newly opened chat.
    func resetTimeline() {
        mentionNavigation.open(selectedChat)
        clearTyping()
        typingMessageRowIDs = [:]
        failedMediaIDs = []
        timelineGeneration = UUID()
        loadMessagesTask?.cancel()
        loadMessagesTask = nil
        messages = []
        quotedMessages = [:]
        requestedQuotedMessageIDs = []
        hasLoadedTimeline = false
        shouldPositionAtUnread = true
        olderMessagesCursor = nil
        hasMoreOlderMessages = false
        hasMoreServerHistory = false
        isLoadingOlderMessages = false
        isLoadingServerHistory = false
        isLoadingMessages = false
        readReceipts = []
        messageRevealRequest = nil
        hasMoreNewerMessages = false
        isLoadingNewerMessages = false
        newerMessagesCursor = nil
        closeThread()
        refreshUnreadThreads()
        refreshBookmarks()
        messagesError = nil
    }

    // MARK: - Reel media

    /// How many reels may resolve at once.
    static let maxConcurrentMediaResolves = 2

    /// Asks the bridge to replace a reel link with its video, up to
    /// `maxConcurrentMediaResolves` at once. Attempts live here rather than in
    /// the row so scrolling and view recreation cannot duplicate a request or retry loop.
    func resolveMedia(_ message: Message, retry: Bool = false) async {
        guard isSignedIn, message.hasUnresolvedReel,
              selectedChatID == message.chatID, !Task.isCancelled,
              resolvingMediaIDs.count < Self.maxConcurrentMediaResolves,
              !resolvingMediaIDs.contains(message.id),
              retry || !failedMediaIDs.contains(message.id) else { return }
        let session = session
        resolvingMediaIDs.insert(message.id)
        failedMediaIDs.remove(message.id)
        defer {
            if self.session == session { resolvingMediaIDs.remove(message.id) }
        }
        do {
            try await APIClient.resolveMedia(chatID: message.chatID, messageID: message.id)
            // The response acknowledges the bridge edit, not its arrival in
            // local sync. Keep the spinner until the original bubble updates,
            // checking local state only for up to ten seconds.
            for _ in 0..<40 {
                guard self.session == session, selectedChatID == message.chatID else { return }
                guard messages.contains(where: { $0.id == message.id && $0.hasUnresolvedReel }) else { return }
                try await Task.sleep(for: .milliseconds(250))
            }
            failedMediaIDs.insert(message.id)
        } catch is CancellationError {
            // Sync replaced the row, or it left the viewport. Do not turn a
            // successful resolution into an error on the replacement row.
        } catch {
            guard self.session == session else { return }
            failedMediaIDs.insert(message.id)
        }
    }
}

private extension Message {
    /// Whether the message still shows a reel link rather than its video.
    var hasUnresolvedReel: Bool {
        attachments?.contains { $0.type == .reel } == true
    }
}
