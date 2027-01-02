import SwiftUI

/// The sidebar: loading and paging the chat list, search, live chat updates,
/// and per-chat actions.
extension ChatStore {
    var isSearchActive: Bool { searchQuery.trimmed.count >= 3 }

    var displayedChats: [Chat] {
        guard !isSearchActive else { return searchResults ?? [] }
        // Reorder only the sidebar, leaving the paging cursor in activity order.
        let drafts = draftChats.values.sorted { $0.startedAt > $1.startedAt }.compactMap { entry -> Chat? in
            guard let chat = entry.chat else { return nil }
            let retained = selectedInboxFilter == .unread && entry.retainedInUnread && chat.isArchived != true
            return retained || chatBelongsToCurrentFilter(chat) || isOpenUnreadListChat(chat) ? chat : nil
        }
        let draftIDs = Set(drafts.map(\.id))
        let pins = pinnedChats.filter { !draftIDs.contains($0.id) }.sorted {
            let left = $0.pinOrder ?? 1, right = $1.pinOrder ?? 1
            return left == right ? $0.id < $1.id : left < right
        }
        let promoted = draftIDs.union(pins.map(\.id))
        return drafts + pins + chats.filter { !promoted.contains($0.id) }
    }

    nonisolated private static func moreRecent(_ lhs: Chat, _ rhs: Chat) -> Bool {
        let left = lhs.lastActivity ?? .distantPast, right = rhs.lastActivity ?? .distantPast
        return left == right ? lhs.id < rhs.id : left > right
    }

    func setDraft(_ present: Bool, for target: ComposerTarget) {
        let id = target.chatID
        var entry = draftChats[id] ?? DraftChat(chat: chat(byID: id))
        if present {
            entry.targets.insert(target, at: 0)
        } else {
            entry.targets.removeAll { $0 == target }
        }
        draftChats[id] = entry.targets.isEmpty ? nil : entry
    }

    private func updateDraftChat(_ chat: Chat) {
        guard let entry = draftChats[chat.id], entry.chat != chat else { return }
        draftChats[chat.id]?.chat = chat
    }

    /// A filter for each connected login, by network and then name, so a
    /// network's logins (such as two Slack workspaces) sit together.
    var networkFilters: [NetworkFilter] {
        let loginCounts = Dictionary(grouping: connectedAccounts, by: \.network).mapValues(\.count)
        return connectedAccounts
            .map { (network: $0.network, filter: NetworkFilter(account: $0, sharesNetwork: loginCounts[$0.network, default: 0] > 1)) }
            .sorted { left, right in
                let byNetwork = left.network.localizedStandardCompare(right.network)
                guard byNetwork == .orderedSame else { return byNetwork == .orderedAscending }
                let byTitle = left.filter.title.localizedStandardCompare(right.filter.title)
                guard byTitle == .orderedSame else { return byTitle == .orderedAscending }
                return (left.filter.subtitle ?? "").localizedStandardCompare(right.filter.subtitle ?? "") == .orderedAscending
            }
            .map(\.filter)
    }

    /// The inbox the selected filter lists; a network filter lists its primary inbox.
    private var selectedInboxFilter: InboxFilter {
        switch selectedFilter {
        case .inbox(let inbox): inbox
        case .network: .primary
        }
    }

    /// Which chat to open when a list first loads.
    /// macOS and iPad auto-select the first chat; iPhone stays manual (nil).
    private var autoSelectedChatID: String? {
        Device.isIPhone ? nil : displayedChats.first?.id
    }

    // MARK: - Navigation

    /// Retains a directly opened chat even when its row isn't in the loaded page.
    /// A chat opened from search results keeps the search, so going back
    /// returns to them; the list then shows results, not the filter's chats.
    func openChat(_ chat: Chat, keepingSearch: Bool = false) {
        if !keepingSearch {
            searchQuery = ""
            if selectedFilter == .inbox(.unread) || !chatBelongsToCurrentFilter(chat) {
                selectedFilter = .inbox(chat.isArchived == true ? .archive : .primary)
            }
        }
        selectedChat = chat
        selectedChatID = chat.id
        chatNavigationID = UUID()
    }

    /// Reopens the chat before the open one in the navigation history.
    func goBackInChatHistory() {
        guard let chat = chatHistory.goBack() else { return }
        openChatFromHistory(chat)
    }

    /// Reopens the chat after the open one in the navigation history.
    func goForwardInChatHistory() {
        guard let chat = chatHistory.goForward() else { return }
        openChatFromHistory(chat)
    }

    /// Opens a history entry with its freshest copy. The filter and any
    /// search stay; a chat outside them opens without a selected row.
    private func openChatFromHistory(_ entry: Chat) {
        let chat = chat(byID: entry.id) ?? entry
        selectedChat = chat
        selectedChatID = chat.id
        chatNavigationID = UUID()
    }

    // MARK: - Loading

    func loadChats() async {
        guard isSignedIn else {
            resetChatList()
            return
        }

        let requestedFilter = selectedFilter
        let shouldPreserveExistingChats = lastLoadedFilterID == requestedFilter.id
        let session = session

        let requestID = UUID()
        latestChatsRequestID = requestID
        isLoadingChats = true
        defer {
            if latestChatsRequestID == requestID {
                isLoadingChats = false
                loadPendingNotificationChat()
            }
        }

        do {
            let response = try await APIClient.listChats(
                inbox: selectedInboxFilter.rawValue,
                accountIDs: requestedFilter.accountIDs
            )
            guard latestChatsRequestID == requestID, selectedFilter.id == requestedFilter.id,
                  self.session == session, !Task.isCancelled else { return }
            if !shouldPreserveExistingChats { chatWindowSize = Self.chatPageSize }

            // A refresh of the same list keeps the older pages already scrolled in.
            var refreshedChats = response.items
            let preservesOlderPages = shouldPreserveExistingChats && chats.count > refreshedChats.count
            if shouldPreserveExistingChats {
                let refreshedIDs = Set(refreshedChats.map(\.id))
                refreshedChats += chats.filter { !refreshedIDs.contains($0.id) }
            }
            pinnedChats = response.pinned ?? []
            if !draftChats.isEmpty {
                for chat in response.items { updateDraftChat(chat) }
                for chat in pinnedChats { updateDraftChat(chat) }
            }
            setChats(Array(refreshedChats.prefix(chatWindowSize)))
            if let selected = pinnedChats.first(where: { $0.id == selectedChatID }) {
                updateSelectedChat(selected)
            }
            if !preservesOlderPages {
                hasMoreChats = response.hasMore
            }
            chatsError = nil
            lastLoadedFilterID = requestedFilter.id

            // A fresh list opens its first chat on macOS/iPad. Refreshes leave
            // the selection alone, including an empty one.
            if selectedChat == nil, !shouldPreserveExistingChats {
                selectedChatID = autoSelectedChatID
            }
        } catch {
            guard latestChatsRequestID == requestID, selectedFilter.id == requestedFilter.id,
                  self.session == session, !Task.isCancelled,
                  !isCancellationLikeError(error) else { return }
            // Rows kept from the previous filter mustn't stand in for this one.
            if !shouldPreserveExistingChats {
                pinnedChats = []
                setChats([])
            }
            chatsError = error.localizedDescription
        }
    }

    func loadMoreChats() async {
        guard isSignedIn, !isLoadingChats, !isLoadingMoreChats,
              !isSearchActive, chatsError == nil,
              lastLoadedFilterID == selectedFilter.id else { return }
        guard hasMoreChats, let lastChat = chats.last else { return }

        let requestedFilter = selectedFilter
        let requestID = latestChatsRequestID
        let session = session

        isLoadingMoreChats = true
        defer { isLoadingMoreChats = false }

        do {
            // Page from the last chat shown, which live updates may have changed.
            let response = try await APIClient.listChats(
                inbox: selectedInboxFilter.rawValue,
                accountIDs: requestedFilter.accountIDs,
                before: lastChat
            )
            guard selectedFilter.id == requestedFilter.id,
                  latestChatsRequestID == requestID, !isLoadingChats,
                  self.session == session,
                  !isSearchActive, !Task.isCancelled else { return }
            let existingIDs = Set(chats.map(\.id))
            let newChats = response.items.filter { !existingIDs.contains($0.id) }
            if !draftChats.isEmpty {
                for chat in newChats { updateDraftChat(chat) }
            }
            // The list animates row changes, but rows animating in below the
            // reader while they scroll make it jump; a page just appears.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                setChats(chats + newChats)
                hasMoreChats = response.hasMore && !response.items.isEmpty
            }
            chatWindowSize = max(chatWindowSize + Self.chatPageSize, chats.count)
        } catch {
            // Scrolling down again retries the same local page.
        }
    }

    // MARK: - Search

    func searchChats() async {
        let query = searchQuery.trimmed
        guard isSignedIn, isSearchActive else {
            resetSearch()
            return
        }

        let requestID = UUID()
        latestSearchRequestID = requestID
        isSearching = false

        let filter = selectedFilter
        let inbox = selectedInboxFilter
        let session = session

        defer {
            if latestSearchRequestID == requestID {
                isSearching = false
                latestSearchRequestID = nil
            }
        }

        do {
            try await Task.sleep(for: .milliseconds(200))
            try Task.checkCancellation()
            isSearching = true
            // Messages search every inbox; the filter's accounts still apply.
            async let messages = APIClient.searchMessages(query: query, accountIDs: filter.accountIDs, cursor: nil)
            let response = try await APIClient.searchChats(
                query: query,
                inbox: inbox.rawValue,
                accountIDs: filter.accountIDs
            )
            let messageResponse = try? await messages
            guard !Task.isCancelled,
                  latestSearchRequestID == requestID,
                  selectedFilter.id == filter.id,
                  self.session == session,
                  searchQuery.trimmed == query else { return }
            searchResults = response.items
            setMessageSearchResults(messageResponse)
        } catch {
            guard !Task.isCancelled, latestSearchRequestID == requestID else { return }
            searchResults = []
            setMessageSearchResults(nil)
        }
    }

    func resetSearch() {
        latestSearchRequestID = nil
        searchResults = nil
        isSearching = false
        setMessageSearchResults(nil)
        messageSearchResults = nil
    }

    // MARK: - Chat actions

    func setChatPinned(_ chatID: String, pinned: Bool) async {
        guard pinningChatIDs.insert(chatID).inserted else { return }
        let session = session
        defer {
            if self.session == session { pinningChatIDs.remove(chatID) }
        }
        do {
            try await APIClient.pinChat(chatID: chatID, pinned: pinned)
            guard self.session == session else { return }
            // Read the cached summary, including the server's saved pin order.
            let updated = try await APIClient.getChat(chatID: chatID)
            guard self.session == session else { return }
            applyChatUpsert(updated)
        } catch {
            guard self.session == session else { return }
            pinError = error.localizedDescription
        }
    }

    func archiveChat(_ chatID: String) async { await setArchived(chatID, archived: true) }
    func unarchiveChat(_ chatID: String) async { await setArchived(chatID, archived: false) }

    private func setArchived(_ chatID: String, archived: Bool) async {
        do {
            try await APIClient.archiveChat(chatID: chatID, archived: archived)
            if draftChats[chatID]?.chat != nil { draftChats[chatID]?.chat?.isArchived = archived }
            removeChatLocally(chatID)
        } catch {
            chatsError = error.localizedDescription
            return
        }
        do { try await notificationService.syncNotificationPreferences() }
        catch { chatsError = "Archive setting saved, but notification preferences could not be updated. Reopen Relay to retry." }
    }

    func muteChat(_ chatID: String) async { await setChatMuted(chatID, muted: true) }
    func unmuteChat(_ chatID: String) async { await setChatMuted(chatID, muted: false) }

    private func setChatMuted(_ chatID: String, muted: Bool) async {
        guard mutingChatIDs.insert(chatID).inserted else { return }
        let session = session
        defer { if self.session == session { mutingChatIDs.remove(chatID) } }
        muteError = nil
        let previous = chat(byID: chatID)
        updateChat(chatID) { $0.isMuted = muted }

        do {
            let updated = try await APIClient.muteChat(chatID: chatID, muted: muted)
            guard self.session == session else { return }
            applyChatUpsert(updated)
        } catch {
            guard self.session == session else { return }
            let message = error.localizedDescription
            // One of the two server writes may have succeeded. Show the actual
            // state instead of restoring a snapshot that can hide a saved mute.
            let actual = try? await APIClient.getChat(chatID: chatID)
            guard self.session == session else { return }
            if let actual {
                applyChatUpsert(actual)
            } else if let previous {
                updateChat(chatID) { $0.isMuted = previous.isMuted }
            }
            try? await notificationService.syncNotificationPreferences()
            guard self.session == session else { return }
            muteError = message
            return
        }
        do { try await notificationService.syncNotificationPreferences() }
        catch {
            guard self.session == session else { return }
            muteError = "Mute setting saved, but notification delivery could not be updated. Reopen Relay to retry."
        }
    }

    func markChatAsRead(_ chatID: String) async {
        let session = session
        notificationService.clearDeliveredNotifications(for: chatID)
        let previous = chat(byID: chatID)
        updateChat(chatID) {
            $0.unreadCount = 0
            $0.hasUnreadMention = false
            $0.isMarkedUnread = false
        }

        do {
            try await APIClient.markChatAsRead(chatID: chatID)
            guard self.session == session else { return }
            if selectedChatID == chatID { mentionNavigation.clear() }
            // Reading the chat also reads its threads.
            if chatID == selectedChatID { refreshUnreadThreads() }
        } catch {
            guard self.session == session else { return }
            if let previous { updateChat(chatID) { $0 = previous } }
            chatsError = error.localizedDescription
        }
    }

    func markChatAsUnread(_ chatID: String) async {
        let session = session
        do {
            let updated = try await APIClient.markChatAsUnread(chatID: chatID)
            guard self.session == session else { return }
            applyChatUpsert(updated)
        } catch {
            guard self.session == session else { return }
            chatsError = error.localizedDescription
        }
    }

    // MARK: - Live updates

    /// Applies a `chat.upserted` summary to the sidebar without a full list
    /// reload. The summary includes filter membership and ordering.
    func applyChatUpsert(_ incoming: Chat) {
        if pendingNotificationChatID == incoming.id {
            let filter = ChatFilter.inbox(incoming.isArchived == true ? .archive : .primary)
            if selectedFilter != filter { selectedFilter = filter }
            chatWindowSize = max(chatWindowSize, chats.count + 1)
        }
        updateSelectedChat(incoming)
        updateDraftChat(incoming)
        // Keep an in-flight search view consistent if it holds this chat.
        if var results = searchResults,
           let index = results.firstIndex(where: { $0.id == incoming.id }),
           results[index] != incoming {
            results[index] = incoming
            searchResults = results
        }

        guard chatBelongsToCurrentFilter(incoming) || isOpenUnreadListChat(incoming) else {
            removeChatLocally(incoming.id, keepingUnlistedSelection: true)
            return
        }

        // Write the pinned list only when this chat's pinned copy changes:
        // any write re-renders the sidebar, and most upserts are new messages
        // in unpinned chats. `displayedChats` orders pins by `pinOrder`.
        let pinnedIndex = pinnedChats.firstIndex { $0.id == incoming.id }
        if incoming.isPinned == true {
            if let pinnedIndex {
                if pinnedChats[pinnedIndex] != incoming { pinnedChats[pinnedIndex] = incoming }
            } else {
                pinnedChats.append(incoming)
            }
        } else if let pinnedIndex {
            pinnedChats.remove(at: pinnedIndex)
        }

        var updated = chats
        if let index = updated.firstIndex(where: { $0.id == incoming.id }) {
            updated[index] = incoming
        } else {
            updated.append(incoming)
        }
        // The core orders chats by activity (sorting_timestamp DESC); mirror
        // that so a freshly-active chat moves to the top of the sidebar.
        updated.sort(by: Self.moreRecent)
        if updated.count > chatWindowSize { hasMoreChats = true }
        setChats(Array(updated.prefix(chatWindowSize)))
    }

    /// A deleted or left room must not reappear via a draft or navigation.
    func forgetChat(_ chatID: String) {
        chatHistory.remove(chatID)
        onDiscardComposers?(chatID)
        if draftChats[chatID] != nil { draftChats[chatID] = nil }
        removeChatLocally(chatID)
    }

    /// Removes a chat from the sidebar and search results, closing it if it
    /// was open rather than jumping to another chat.
    ///
    /// With `keepingUnlistedSelection`, an open chat outside the sidebar's
    /// rows stays open: one kept across a filter change, or opened from
    /// search or history. A listed chat leaving its filter, as when it's
    /// archived, still closes.
    func removeChatLocally(_ chatID: String, keepingUnlistedSelection: Bool = false) {
        var wasListed = false
        // Upserts for chats outside the current filter land here constantly;
        // only write the lists that actually hold the chat.
        if let index = pinnedChats.firstIndex(where: { $0.id == chatID }) {
            pinnedChats.remove(at: index)
            wasListed = true
        }
        if chats.contains(where: { $0.id == chatID }) {
            setChats(chats.filter { $0.id != chatID })
            wasListed = true
        }
        if var results = searchResults, let index = results.firstIndex(where: { $0.id == chatID }) {
            results.remove(at: index)
            searchResults = results
        }
        // Until a new filter's list loads, the rows are the old filter's.
        let isListed = wasListed && lastLoadedFilterID == selectedFilter.id
        if selectedChatID == chatID, isListed || !keepingUnlistedSelection {
            selectedChatID = nil
        }
    }

    /// Drops a chat that stayed listed only while it was open, such as a chat
    /// read from the Unread list.
    func removeChatIfFilteredOut(_ chatID: String) {
        guard let chat = chats.first(where: { $0.id == chatID }) ?? pinnedChats.first(where: { $0.id == chatID }),
              !chatBelongsToCurrentFilter(chat) else { return }
        removeChatLocally(chatID)
    }

    /// Remember a departing draft before removing its read row. The open
    /// row's identity survives clearing the draft, even outside the loaded page.
    func updateUnreadDraftSelection(previousID: Chat.ID?) {
        if selectedInboxFilter == .unread, let previousID,
           let chat = draftChats[previousID]?.chat, isListedInUnread(chat) {
            draftChats[previousID]?.retainedInUnread = true
        }
        openedUnreadDraftID = selectedChatID.flatMap { id in
            guard selectedInboxFilter == .unread, !isSearchActive,
                  let entry = draftChats[id], let chat = entry.chat,
                  entry.retainedInUnread || chatBelongsToCurrentFilter(chat) else { return nil }
            return id
        }
    }

    /// Keep a read chat while open, but don't add unlisted selections.
    private func isOpenUnreadListChat(_ chat: Chat) -> Bool {
        selectedInboxFilter == .unread && chat.id == selectedChatID && isListedInUnread(chat)
    }

    private func isListedInUnread(_ chat: Chat) -> Bool {
        chat.isArchived != true && (openedUnreadDraftID == chat.id
            || chats.contains { $0.id == chat.id } || pinnedChats.contains { $0.id == chat.id })
    }

    /// Mirrors the core's inbox and exact account filtering for chat events.
    func chatBelongsToCurrentFilter(_ chat: Chat) -> Bool {
        if case .network(let network) = selectedFilter,
           chat.accountID != network.accountID {
            return false
        }
        switch selectedInboxFilter {
        case .primary: return chat.isArchived != true
        case .archive: return chat.isArchived == true
        case .unread: return chat.unreadCount > 0 || chat.isMarkedUnread == true
        }
    }

    // MARK: - Storage

    private func setChats(_ newChats: [Chat]) {
        if let selected = newChats.first(where: { $0.id == selectedChatID }) {
            updateSelectedChat(selected)
        }
        // Skip identical commits: a database reload often equals the
        // event-applied sidebar state.
        guard newChats != chats else { return }
        chats = newChats
        resolveNotificationChat()
    }

    private func updateSelectedChat(_ incoming: Chat) {
        guard incoming.id == selectedChatID, incoming != selectedChat else { return }
        selectedChat = incoming
    }

    /// Applies an optimistic change to every copy of a chat.
    private func updateChat(_ chatID: String, _ mutate: (inout Chat) -> Void) {
        if var draftChat = draftChats[chatID]?.chat {
            mutate(&draftChat)
            draftChats[chatID]?.chat = draftChat
        }
        if var selected = selectedChat, selected.id == chatID {
            mutate(&selected)
            selectedChat = selected
        }
        if let index = chats.firstIndex(where: { $0.id == chatID }) {
            mutate(&chats[index])
        }
        if let index = pinnedChats.firstIndex(where: { $0.id == chatID }) {
            mutate(&pinnedChats[index])
        }
        if var results = searchResults,
           let searchIndex = results.firstIndex(where: { $0.id == chatID }) {
            mutate(&results[searchIndex])
            searchResults = results
        }
    }

    /// Starts over for another filter. The open chat stays open, unselected
    /// in the new list if it isn't there, and the current rows stay on screen
    /// until the new list replaces them in one animated change: chats in both
    /// lists move into place and the rest leave, instead of the list blanking
    /// first. The rows still belong to the old filter, so paging waits for the
    /// new list (`lastLoadedFilterID`).
    func prepareForFilterChange() {
        for (id, entry) in draftChats where entry.retainedInUnread {
            draftChats[id]?.retainedInUnread = false
        }
        updateUnreadDraftSelection(previousID: nil)
        pinningChatIDs = []
        pinError = nil
        hasMoreChats = false
        chatWindowSize = Self.chatPageSize
        chatsError = nil
    }

    func resetChatList() {
        pinnedChats = []
        pinningChatIDs = []
        pinError = nil
        setChats([])
        selectedChatID = nil
        hasMoreChats = false
        lastLoadedFilterID = nil
        chatWindowSize = Self.chatPageSize
        chatsError = nil
    }
}
