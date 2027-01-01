import Foundation
import Observation

/// One open thread: its root and replies. `ChatStore` owns the open thread
/// and forwards the chat's realtime messages to it; replies go through
/// ChatStore's shared outbox from the thread's own `Composer`.
@MainActor
@Observable
final class ThreadStore {
    /// The chat as it was when the thread opened.
    let chat: Chat
    let rootID: String
    let timelineLog = TimelineLog()
    var chatID: String { chat.id }

    /// The thread's first message. Nil until loaded when the thread opened
    /// from a reply whose root isn't in the timeline.
    private(set) var root: Message? {
        didSet { rootAndReplies = Self.rootAndReplies(root: root, replies: replies) }
    }
    /// Replies, oldest first. Server-fetched replies have no timeline
    /// position, so the thread orders by time like the network does.
    private(set) var replies: [Message] = [] {
        didSet { rootAndReplies = Self.rootAndReplies(root: root, replies: replies) }
    }
    /// The root leads the thread like any other message. Stored, so every
    /// read between changes returns the same array.
    private var rootAndReplies: [Message]
    private(set) var quotedMessages: [Message.ID: Message] = [:]
    private(set) var hasLoadedTimeline = false
    private(set) var isLoadingTimeline = false
    private(set) var messageRevealRequest: MessageRevealRequest?
    /// The reply an unread thread opened at, under the "New Messages" divider.
    private(set) var firstUnreadMessageID: Message.ID?
    var error: String?

    @ObservationIgnored private weak var chatStore: ChatStore?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadingQuotedMessageIDs: Set<Message.ID> = []
    @ObservationIgnored private var timelineMessagesFilter = TimelineMessagesFilter()

    init(chat: Chat, rootID: String, root: Message?, chatStore: ChatStore) {
        self.chat = chat
        self.rootID = rootID
        self.root = root
        self.rootAndReplies = Self.rootAndReplies(root: root, replies: [])
        self.chatStore = chatStore
    }

    private static func rootAndReplies(root: Message?, replies: [Message]) -> [Message] {
        (root.map { [$0] } ?? []) + replies
    }

    // MARK: - Loading

    /// Shows the local replies, then fetches the thread from the server, since
    /// sync only delivers replies sent while this device followed the chat. A
    /// resync after reconnecting passes `fetchingHistory: false`: the history
    /// was fetched when the thread opened, and sync has kept it current since.
    func load(fetchingHistory: Bool = true) {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            await loadLocal()
            guard fetchingHistory, !Task.isCancelled else { return }
            do {
                try await APIClient.loadThreadHistory(chatID: chatID, threadRootID: rootID)
                guard !Task.isCancelled else { return }
                await loadLocal()
            } catch {
                guard !Task.isCancelled, replies.isEmpty else { return }
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
        if messageRevealRequest?.isMention == true {
            chatStore?.mentionNavigation.cancelReveal()
        }
        messageRevealRequest = nil
    }

    func revealMessage(_ message: Message, isMention: Bool) {
        // Keep a specifically requested older reply even when the thread's
        // ordinary listing is capped at its most recent replies.
        upsert([message])
        messageRevealRequest = MessageRevealRequest(messageID: message.id, isMention: isMention)
    }

    private func loadLocal() async {
        isLoadingTimeline = true
        defer { isLoadingTimeline = false }
        do {
            let output = try await APIClient.listThread(chatID: chatID, threadRootID: rootID)
            guard !Task.isCancelled else { return }
            if let root = output.root { self.root = root }
            await loadQuotedMessages(for: (root.map { [$0] } ?? []) + output.items)
            guard !Task.isCancelled else { return }
            upsert(output.items)
            if !hasLoadedTimeline { openAtFirstUnreadReply(output.firstUnreadID) }
            hasLoadedTimeline = true
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    /// Opens an unread thread at its first new reply, as a chat opens at its
    /// first unread message, unless something asked to reveal another one.
    private func openAtFirstUnreadReply(_ replyID: Message.ID?) {
        guard let replyID, messageRevealRequest == nil, replies.contains(where: { $0.id == replyID }) else { return }
        firstUnreadMessageID = replyID
        messageRevealRequest = MessageRevealRequest(messageID: replyID, alignsTop: true)
    }

    /// Applies the chat's changed messages, keeping the root and this
    /// thread's replies. Every copy the core sends is complete.
    func upsert(_ incoming: [Message]) {
        // Every change in the chat arrives here while the thread is open;
        // most belong to other threads or the main timeline.
        let quotedIDs = Set(replies.compactMap(\.linkedMessageID) + [root?.linkedMessageID].compactMap { $0 })
        for message in incoming where quotedIDs.contains(message.id) || quotedMessages[message.id] != nil {
            quotedMessages[message.id] = message
        }
        if let newRoot = incoming.last(where: { $0.id == rootID }), newRoot != root {
            root = newRoot
        }
        // Quotes can point into the main chat, as when Dot answers a quoted
        // message with a thread reply. Keep that context available here too.
        let threadMessages = incoming.filter { $0.id == rootID || $0.threadRootID == rootID }
        if !threadMessages.isEmpty {
            Task { await loadQuotedMessages(for: threadMessages) }
        }
        let threadReplies = incoming.filter { $0.id != rootID && $0.threadRootID == rootID }
        guard !threadReplies.isEmpty else { return }
        var byID = Dictionary(replies.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for message in threadReplies {
            byID[message.id] = message
        }
        let updated = byID.values.sorted { ($0.timestamp, $0.numericSortKey, $0.id) < ($1.timestamp, $1.numericSortKey, $1.id) }
        if updated != replies { replies = updated }
    }
}

// MARK: - TimelineSource

extension ThreadStore: TimelineSource {
    var timelineChat: Chat? { chat }

    var composerTarget: ComposerTarget? {
        ComposerTarget(chatID: chatID, threadRootID: rootID)
    }

    var timelineMessages: [Message] {
        let shownByOutgoingRows = Set(timelineOutgoingMessages.flatMap(\.confirmedMessageIDs))
        return timelineMessagesFilter.messages(rootAndReplies, hiding: shownByOutgoingRows, from: root == nil ? 0 : 1)
    }

    var timelineOutgoingMessages: [OutgoingMessage] {
        chatStore?.outgoingMessages(in: self) ?? []
    }

    var typingBubble: TypingBubble? { nil }
    var typingMessageRowIDs: [Message.ID: String] { [:] }
    var readReceipts: [ReadReceipt] { [] }
    /// A thread always loads whole, up to its newest reply.
    var hasMoreNewerTimeline: Bool { false }
    var timelineWindowID: UUID { Self.wholeThreadWindowID }
    private static let wholeThreadWindowID = UUID()
    func loadNewerTimeline() async {}
    func showLatestTimeline() {}
    func finishMessageReveal(_ request: MessageRevealRequest, reached: Bool) {
        guard messageRevealRequest?.id == request.id else { return }
        messageRevealRequest = nil
        guard request.isMention, chatStore?.isThreadPresented == true, chatStore?.activeThread === self else { return }
        if reached {
            chatStore?.mentionNavigation.didReveal(request.messageID)
        } else {
            chatStore?.mentionNavigation.failedToReveal(request.messageID, error: "Couldn’t reach this mention. Tap to try again.")
        }
    }
    /// Resolves quotes outside this thread through the same local lookup the
    /// main chat uses. The quoted message stays outside the thread's replies.
    func loadQuotedMessages(for messages: [Message]) async {
        let loadedIDs = Set(replies.map(\.id) + messages.map(\.id) + [rootID])
        let missingIDs = Set(messages.compactMap(\.linkedMessageID)).filter {
            !$0.isEmpty && !loadedIDs.contains($0) && quotedMessages[$0] == nil
                && !loadingQuotedMessageIDs.contains($0)
        }
        guard !missingIDs.isEmpty else { return }
        loadingQuotedMessageIDs.formUnion(missingIDs)
        defer { loadingQuotedMessageIDs.subtract(missingIDs) }
        do {
            // The core accepts at most 100 IDs in one lookup.
            let ids = Array(missingIDs)
            for start in stride(from: 0, to: ids.count, by: 100) {
                let batch = Array(ids[start..<min(start + 100, ids.count)])
                let found = try await APIClient.getMessages(chatID: chatID, messageIDs: batch)
                guard !Task.isCancelled else { return }
                for message in found { quotedMessages[message.id] = message }
            }
        } catch {
            // A later history load, sync update or quote tap can retry.
        }
    }
    var isLoadingOlderTimeline: Bool { false }
    var canLoadServerHistory: Bool { false }
    var timelineError: String? { error }

    func loadTimeline() async {
        load()
    }

    func loadOlderTimeline() async {}
    func loadServerHistory() async {}
}
