import Foundation
import Observation

/// Observable UI state for the chat list, open timeline, and composer. The
/// Matrix database owns persistence; local events update the displayed values.
/// Reconnects and missed events reload the relevant pages from that database.
///
/// Stored state and the session lifecycle live here; the extensions beside
/// this file implement the chat list, the open timeline, and sending. Swift's
/// `private` does not cross files, so state those extensions write has an
/// internal setter. Views write only the selection, filter, and query.
@MainActor
@Observable
final class ChatStore {
    /// Matches the core's `list-chats` page size.
    static let chatPageSize = 25

    private let realtimeService: RealtimeService
    let notificationService: NotificationService

    private(set) var isSignedIn = false
    /// Replaced on sign-in and sign-out so results from the previous session are dropped.
    @ObservationIgnored private(set) var session = UUID()

    // MARK: Chat list

    var chats: [Chat] = []
    var pinnedChats: [Chat] = []
    /// Drafts belong to their parent chat in the sidebar. Keep its summary
    /// even when a search or a filter change takes it outside the loaded page.
    struct DraftChat {
        var chat: Chat?
        var targets: [ComposerTarget] = []
    }
    var draftChats: [Chat.ID: DraftChat] = [:]
    /// A promoted draft can be in Unread without being in the loaded page.
    @ObservationIgnored var openedUnreadDraftID: Chat.ID?
    var pinningChatIDs: Set<String> = []
    var mutingChatIDs: Set<String> = []
    var muteError: String?
    var pinError: String?
    var hasMoreChats = false
    var isLoadingMoreChats = false
    var isLoadingChats = false
    /// The core's sync status. Reading the local database is instant; the
    /// network catch-up behind it is what this tracks. It reads `waiting`
    /// whenever local updates are off, so it already shows catching up on
    /// the first frame after the iOS app returns to the foreground.
    private(set) var syncStatus: MatrixSyncStatus = .waiting
    var chatsError: String?
    var selectedFilter: ChatFilter = .inbox(.primary) {
        didSet {
            guard oldValue.id != selectedFilter.id else { return }
            resetSearch()
            prepareForFilterChange()
        }
    }
    private(set) var connectedAccounts: [Account] = []
    private(set) var currentUserProfile: ChatParticipant?

    var searchQuery = ""
    var searchResults: [Chat]?
    /// Messages matching the search, below the matching chats; nil until the
    /// search has run.
    var messageSearchResults: [Message]?
    /// The chats of `messageSearchResults`, light copies for their rows.
    var messageSearchChats: [Chat.ID: Chat] = [:]
    var hasMoreMessageSearchResults = false
    var isLoadingMoreMessageSearchResults = false
    @ObservationIgnored var messageSearchCursor: String?
    var isSearching = false
    @ObservationIgnored var latestSearchRequestID: UUID?
    @ObservationIgnored var latestChatsRequestID: UUID?
    @ObservationIgnored var lastLoadedFilterID: String?
    /// How many chats the sidebar holds: the first page plus pages scrolled in.
    @ObservationIgnored var chatWindowSize = ChatStore.chatPageSize

    // MARK: Notification taps

    /// The chat whose timeline is on screen, so its banners stay quiet and
    /// the covered iPhone sidebar can disable its filter menu.
    var visibleChatID: String?
    /// A tapped notification's chat, held until it can be selected.
    @ObservationIgnored private(set) var pendingNotificationChatID: String?
    /// The thread to open over that chat, for a notified thread reply.
    @ObservationIgnored private var pendingNotificationThreadRootID: String?
    /// Changes whenever an action opens a chat, including one outside the sidebar.
    var chatNavigationID: UUID?
    @ObservationIgnored private var notificationChatTask: Task<Void, Never>?
    @ObservationIgnored private var notificationChatRequestID = UUID()

    // MARK: Open chat

    /// The open chat. A snapshot, so a chat outside the loaded sidebar
    /// (a search result or a notification tap) stays open.
    var selectedChat: Chat?
    /// The chats opened before and after this one, for Back and Forward.
    let chatHistory = ChatNavigationHistory()

    var selectedChatID: String? {
        didSet {
            guard oldValue != selectedChatID else { return }
            selectedChat = selectedChatID.flatMap { chat(byID: $0) }
            openedUnreadDraftID = selectedChatID.flatMap { id in
                guard selectedFilter == .inbox(.unread), !isSearchActive,
                      let chat = draftChats[id]?.chat, chatBelongsToCurrentFilter(chat) else { return nil }
                return id
            }
            if let oldValue {
                removeChatIfFilteredOut(oldValue)
                onChatClosed?(oldValue)
            }
            if let selectedChat { chatHistory.visit(selectedChat) }
            timelineLog = TimelineLog()
            resetTimeline()
            updateMessageSubscriptions()

            // The store owns the database read so view recreation cannot cancel it.
            if let chatID = selectedChatID {
                notificationService.clearDeliveredNotifications(for: chatID)
                loadMessagesTask = Task { [weak self] in
                    await MatrixRuntime.shared.openedRoom(chatID)
                    guard !Task.isCancelled else { return }
                    await self?.loadMessages()
                }
            } else {
                Task { await MatrixRuntime.shared.openedRoom(nil) }
            }
        }
    }

    /// The open chat's main timeline, oldest first. Thread replies kept to
    /// their thread live in `activeThread` instead.
    var messages: [Message] = []
    private(set) var timelineLog = TimelineLog()
    /// The latest thread opened from the timeline. It outlives its
    /// presentation, so the inspector keeps its content while it hides.
    var activeThread: ThreadStore?
    /// The open chat's threads with replies you haven't read, for the toolbar.
    var unreadThreads: [Message] = []
    /// Thread roots marked as read whose refreshed summaries haven't arrived
    /// yet, so their unread dots clear at once.
    var threadRootIDsMarkedRead: Set<String> = []
    /// Unread threads already shown automatically, by root and reply count,
    /// so reopening a chat doesn't show the same activity again.
    @ObservationIgnored var autoShownThreadKeys: Set<String> = []
    /// The open chat's bookmarked messages, which rows observe on their own.
    let messageBookmarks = MessageBookmarks()
    @ObservationIgnored var bookmarksTask: Task<Void, Never>?
    @ObservationIgnored var unreadThreadsTask: Task<Void, Never>?
    var isThreadPresented = false {
        didSet {
            guard !isThreadPresented, let activeThread else { return }
            activeThread.cancel()
            onThreadClosed?(ComposerTarget(chatID: activeThread.chatID, threadRootID: activeThread.rootID))
        }
    }
    /// A loaded message the open timeline should scroll to, such as a search
    /// result; the timeline clears it once it has.
    var messageRevealRequest: MessageRevealRequest?
    let mentionNavigation = MentionNavigation()
    /// Whether the loaded messages stop short of the newest, as after
    /// jumping to an older message. Newer pages then load as the reader
    /// scrolls down, and new messages wait in the database until they do.
    var hasMoreNewerMessages = false
    var isLoadingNewerMessages = false
    @ObservationIgnored var newerMessagesCursor: String?
    /// Changes whenever the loaded messages are replaced by another stretch of
    /// the conversation, so the timeline lays out afresh.
    var timelineWindowID = UUID()
    /// Whether the open chat's first page has arrived.
    var hasLoadedTimeline = false
    @ObservationIgnored var shouldPositionAtUnread = true
    /// Whether the local database has older pages; these load on scroll.
    var hasMoreOlderMessages = false
    /// Whether the server may hold history older than the local database.
    /// These pages load only on an explicit request.
    var hasMoreServerHistory = false
    /// Messages the open timeline's replies quote that are older than its
    /// loaded pages, read from the local database by ID.
    var quotedMessages: [Message.ID: Message] = [:]
    /// Quoted IDs already looked up for the open chat, found or not, so a
    /// quote older than the local database costs one miss, not one per update.
    @ObservationIgnored var requestedQuotedMessageIDs: Set<Message.ID> = []
    /// How far each other participant has read the open chat.
    var readReceipts: [ReadReceipt] = []
    var typingParticipants: [ChatParticipant] = []
    var typingBubble: TypingBubble?
    /// Preserve the typing row's identity after its real message arrives.
    var typingMessageRowIDs: [Message.ID: String] = [:]
    @ObservationIgnored var typingExpirationTask: Task<Void, Never>?
    /// Every chat's typing, for the chat list. Rows observe their own chat's
    /// entry, not this store.
    let chatListTyping = ChatListTyping()
    var isLoadingOlderMessages = false
    var isLoadingServerHistory = false
    var isLoadingMessages = false
    var resolvingMediaIDs: Set<String> = []
    var failedMediaIDs: Set<String> = []
    var messagesError: String?
    /// Replaced whenever the open chat changes, so a request for the previous
    /// chat cannot write into the new timeline.
    @ObservationIgnored var timelineGeneration = UUID()
    @ObservationIgnored var olderMessagesCursor: String?
    @ObservationIgnored var loadMessagesTask: Task<Void, Never>?
    @ObservationIgnored var timelineMessagesFilter = TimelineMessagesFilter()

    // MARK: Outbox

    /// New messages use independent optimistic outbox items.
    var outgoingMessagesByChatID: [String: [OutgoingMessage]] = [:] {
        didSet { updateMessageSubscriptions() }
    }
    @ObservationIgnored var outgoingSendTasks: [OutgoingMessage.ID: Task<Void, Never>] = [:]
    /// Carries exact outbox identity across the local-to-canonical handoff.
    @ObservationIgnored var onOutgoingMessageConfirmed: ((OutgoingMessage.ID, Message) -> Void)?
    /// A permanently removed chat, or all chats on sign-out.
    @ObservationIgnored var onDiscardComposers: ((Chat.ID?) -> Void)?
    /// Called with a chat as it closes, so its composers end their replies and edits.
    @ObservationIgnored var onChatClosed: ((String) -> Void)?
    /// Called with a thread's composer as the thread closes. The inspector
    /// keeps the thread's views while hidden, so the composer must let go.
    @ObservationIgnored var onThreadClosed: ((ComposerTarget) -> Void)?

    @ObservationIgnored private var resyncTask: Task<Void, Never>?

    init(
        realtimeService: RealtimeService,
        notificationService: NotificationService
    ) {
        self.realtimeService = realtimeService
        self.notificationService = notificationService
        realtimeService.onEvent = { [weak self] event in
            self?.handle(event)
        }
    }

    /// Convenience for view previews.
    convenience init() {
        self.init(realtimeService: RealtimeService(), notificationService: NotificationService())
    }

    func chat(byID chatID: String) -> Chat? {
        if selectedChat?.id == chatID { return selectedChat }
        return chats.first { $0.id == chatID }
            ?? pinnedChats.first { $0.id == chatID }
            ?? searchResults?.first { $0.id == chatID }
            ?? draftChats[chatID]?.chat
    }

    /// Whether the chat list may still be behind the server.
    var isCatchingUp: Bool { isSignedIn && syncStatus.isCatchingUp }

    /// The login a chat's `accountID` names, with its network's name and logo.
    func account(forAccountID accountID: String?) -> Account? {
        guard let accountID else { return nil }
        return connectedAccounts.first { $0.accountID == accountID }
    }

    /// The image badging each login's chat avatars; see `Account.badgeImageURL`.
    var networkImageURLsByAccountID: [String: String] {
        connectedAccounts.networkImageURLs
    }

    /// The bridged network name for a connected account, such as "WhatsApp".
    func networkName(forAccountID accountID: String?) -> String? {
        account(forAccountID: accountID)?.network
    }

    // MARK: - Lifecycle

    func setSignedIn(_ signedIn: Bool) async {
        guard signedIn != isSignedIn else { return }

        realtimeService.reset()
        isSignedIn = signedIn
        session = UUID()
        clearState()
        guard signedIn else { return }

        let session = session
        await loadChats()
        guard self.session == session else { return }
        realtimeService.start()
        await loadSession()
    }

    private func loadSession() async {
        let session = session
        do {
            let output = try await APIClient.getSession()
            guard self.session == session else { return }
            // Each reconnection reads it again; unchanged values leave the
            // chat list alone.
            if currentUserProfile != output.user { currentUserProfile = output.user }
            if connectedAccounts != output.accounts { connectedAccounts = output.accounts }
        } catch {
            // Non-critical; chat and realtime loading remain usable.
        }
    }

    /// Tracks whether Relay is frontmost. iOS also suspends local updates in
    /// the background; they resync when it returns.
    func setAppActive(_ active: Bool) {
        notificationService.setAppActive(active)
        if !active { clearAllTyping() }
        #if os(iOS)
        if !active { realtimeService.stop() }
        #endif
        guard active else { return }
        // Also retries a stream that failed to start; a running one is untouched.
        if isSignedIn { realtimeService.start() }
        resolveNotificationChat()
        loadPendingNotificationChat()
    }

    /// Hands the Matrix store to the share extension whenever it asks, and
    /// resumes local updates once it's done. Runs for the app's lifetime.
    func observeShareExtension() async {
        await withDiscardingTaskGroup { group in
            group.addTask {
                for await _ in CoreHandoff.requested.notifications() {
                    await self.yieldToShareExtension()
                }
            }
            group.addTask {
                for await _ in CoreHandoff.released.notifications() {
                    await self.resumeAfterShareExtension()
                }
            }
        }
    }

    /// The share lock keeps the store closed until the share is over.
    private func yieldToShareExtension() async {
        // A suspended app hears the request only once it resumes, usually
        // after the share is over, and possibly after the release.
        guard MatrixRuntime.isShareUnderway else { return }
        realtimeService.stop()
        await MatrixRuntime.shared.closeWhenIdle()
    }

    /// The next command reopens the store; reconnecting resyncs what changed.
    private func resumeAfterShareExtension() {
        #if os(iOS)
        guard notificationService.isAppActive else { return }
        #endif
        if isSignedIn { realtimeService.start() }
    }

    private func clearState() {
        mutingChatIDs = []
        muteError = nil
        resolvingMediaIDs = []
        failedMediaIDs = []
        notificationChatTask?.cancel()
        notificationChatTask = nil
        notificationChatRequestID = UUID()
        if !isSignedIn {
            onDiscardComposers?(nil)
            draftChats = [:]
            pendingNotificationChatID = nil
            pendingNotificationThreadRootID = nil
            chatNavigationID = nil
        }
        chatHistory.reset()
        resyncTask?.cancel()
        resyncTask = nil
        // Clearing the selection also resets the open timeline.
        resetChatList()
        activeThread = nil
        connectedAccounts = []
        currentUserProfile = nil
        searchQuery = ""
        resetSearch()
        for task in outgoingSendTasks.values {
            task.cancel()
        }
        outgoingSendTasks = [:]
        outgoingMessagesByChatID = [:]
    }

    /// Subscribes to message events for the open chat and every chat with
    /// outgoing messages still awaiting their echo.
    private func updateMessageSubscriptions() {
        var ids = Set(outgoingMessagesByChatID.filter { !$0.value.isEmpty }.keys)
        if let selectedChatID { ids.insert(selectedChatID) }
        realtimeService.setMessageChats(ids)
    }

    // MARK: - Notification taps

    /// Retain a tap through startup, sync, and a room outside the loaded sidebar.
    func openNotificationChat(_ chatID: String, threadRootID: String? = nil) {
        guard !chatID.isEmpty else { return }
        notificationChatTask?.cancel()
        notificationChatTask = nil
        notificationChatRequestID = UUID()
        pendingNotificationChatID = chatID
        pendingNotificationThreadRootID = threadRootID
        searchQuery = ""
        resolveNotificationChat()
        loadPendingNotificationChat()
    }

    /// Selects the pending chat once the app is active and the chat is known,
    /// and opens a notified reply's thread over it. Opening the chat resets
    /// its timeline, closing any thread, so the thread opens after.
    func resolveNotificationChat() {
        guard notificationService.isAppActive,
              let id = pendingNotificationChatID, let chat = chat(byID: id) else { return }
        pendingNotificationChatID = nil
        openChat(chat)
        if let rootID = pendingNotificationThreadRootID {
            pendingNotificationThreadRootID = nil
            showThread(rootID: rootID, chatID: chat.id)
        }
    }

    /// Fetches the pending chat directly, for one outside the loaded sidebar.
    func loadPendingNotificationChat() {
        guard notificationService.isAppActive, isSignedIn,
              let id = pendingNotificationChatID,
              !isLoadingChats, notificationChatTask == nil else { return }
        let session = session
        let requestID = UUID()
        notificationChatRequestID = requestID
        notificationChatTask = Task { [weak self] in
            guard let self else { return }
            defer { if notificationChatRequestID == requestID { notificationChatTask = nil } }
            do {
                let chat = try await APIClient.getChat(chatID: id)
                guard !Task.isCancelled, pendingNotificationChatID == id,
                      self.session == session else { return }
                applyChatUpsert(chat)
            } catch {
                // A room not yet present stays pending for its local sync event.
            }
        }
    }

    // MARK: - Realtime events

    private func handle(_ event: RealtimeEvent) {
        switch event {
        case .connected(let requiresResync):
            clearAllTyping()
            notificationService.notificationPreferencesChanged()
            if requiresResync { scheduleResync() }
            // The session read at sign-in can fail, as when iOS launches
            // the app in the background with the store closed, and logins
            // and their network logos change; reading it again on every
            // connection keeps the chat list's badges and filters current.
            Task { await loadSession() }
        case .disconnected:
            clearAllTyping()
            // Nothing arrives until the stream reconnects and reports again.
            syncStatus = .waiting
        case .resyncRequired:
            clearAllTyping()
            scheduleResync()
        case .notificationPreferencesChanged:
            notificationService.notificationPreferencesChanged()
        case .syncStatusChanged(let status):
            syncStatus = status
        case .chatUpserted(let chat):
            chatListTyping.chatUpdated(chat)
            applyChatUpsert(chat)
        case .chatDeleted(let chatID):
            forgetChat(chatID)
        case .messagesUpserted(let chatID, let incoming, let newMessageIDs):
            #if os(iOS)
            // Only the visible conversation sounds. Other chats' foreground
            // pushes show their banners quietly.
            if notificationService.isAppActive, syncStatus == .ok, visibleChatID == chatID {
                for message in incoming where newMessageIDs.contains(message.id)
                    && !message.isSender && !message.isDeletedMessage && message.isNotice != true
                    && (!message.isHiddenThreadReply || (isThreadPresented && activeThread?.rootID == message.threadRootID)) {
                    notificationService.messageSounds.received(
                        messageID: message.id, timestamp: message.timestamp,
                        isMuted: chat(byID: chatID)?.isMuted == true,
                        isMention: message.isPersonalMention == true
                    )
                }
            }
            #endif
            // Reconcile first so a confirmed send never renders twice.
            reconcileOutgoingMessages(with: incoming, chatID: chatID)
            if isThreadPresented, let activeThread, chatID == activeThread.chatID {
                activeThread.upsert(incoming)
            }
            // Background chats read their timeline from the database on open.
            if chatID == selectedChatID {
                mentionNavigation.receive(incoming)
                let visible = messagesInLoadedWindow(incoming.filter { !$0.isHiddenThreadReply })
                upsertMessages(visible)
                if incoming.contains(where: { $0.threadRootID != nil }) { refreshUnreadThreads() }
                Task { await loadQuotedMessages(for: visible) }
            }
        case .receiptUpdated(let chatID, let receipts):
            if chatID == selectedChatID, readReceipts != receipts { readReceipts = receipts }
        case .typingUpdated(let chatID, let participants):
            if chatID == selectedChatID { updateTyping(participants) }
            updateListTyping(chatID: chatID, participants: participants)
        case .bookmarksChanged:
            refreshBookmarks(coalescing: true)
        case .failed(let message):
            clearAllTyping()
            messagesError = message
        }
    }

    /// Reloads the chat list and open timeline after a short pause that
    /// coalesces bursts of missed events.
    private func scheduleResync() {
        resyncTask?.cancel()
        resyncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            await loadChats()
            await loadMessages()
            refreshBookmarks()
            if isThreadPresented { activeThread?.load(fetchingHistory: false) }
        }
    }

    // MARK: - Errors

    /// Shows a timeline or composer failure in the composer banner.
    func handleMessageError(_ error: any Error) {
        if isCancellationLikeError(error) { return }
        messagesError = error.localizedDescription
    }

    /// Clears the banner of the timeline a composer belongs to, after it succeeds.
    func clearMessageError(in target: ComposerTarget) {
        if target.isThread {
            if activeThread?.rootID == target.threadRootID { activeThread?.error = nil }
        } else {
            messagesError = nil
        }
    }

    /// Shows a composer failure in the banner of the timeline it came from.
    func handleMessageError(_ error: any Error, in target: ComposerTarget) {
        guard target.isThread else { return handleMessageError(error) }
        guard !isCancellationLikeError(error), let activeThread, activeThread.rootID == target.threadRootID else { return }
        activeThread.error = error.localizedDescription
    }

    /// Besides `CancellationError`, a cancelled core operation surfaces as an
    /// error whose message says so.
    func isCancellationLikeError(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        return error.localizedDescription.localizedStandardContains("cancelled")
            || error.localizedDescription.localizedStandardContains("canceled")
    }
}
