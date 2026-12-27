import Foundation

/// The last derived message rows of a timeline. `ChatTimelineView`'s body also
/// runs for typing, the outbox, loading state and the composer, and rebuilding
/// every row from all loaded messages each time grows with history; this hands
/// back the previous rows while their inputs are unchanged. When only the
/// newest messages change, as when one arrives or gets a reaction, it
/// rebuilds just the rows from there down; any other change rebuilds them all.
final class TimelineEntriesCache {
    /// Inputs every row depends on; a change rebuilds all of them.
    private struct RowInputs: Equatable {
        let firstUnreadID: String?
        let isThread: Bool
        let quotedMessages: [Message.ID: Message]
    }

    /// Inputs only the newest row depends on.
    private struct NewestRowInputs: Equatable {
        let followingTypingSenderID: String?
        let followingRowContinues: Bool
    }

    /// Receipt changes update captions independently. Rows only need rebuilding
    /// when that caption changes whether the newest bubble joins the typing row.
    private struct CaptionInputs: Equatable {
        let messagesStorage: UnsafeRawPointer?
        let messageCount: Int
        let readReceipts: [ReadReceipt]
        let groupMemberCount: Int?
    }

    private struct ItemInputs: Equatable {
        let entriesRevision: Int
        let outgoing: [OutgoingTimelineEntry]
        let deliveryCaption: DeliveryIndicator?
        let deliveryCaptionRowID: Message.ID?
        let seenCaption: DeliveryIndicator?
        let typing: TypingBubble?
        let typingIsLeaving: Bool
        let messageRowIDs: [Message.ID: String]
    }

    private var rowInputs: RowInputs?
    private var newestRowInputs = NewestRowInputs(followingTypingSenderID: nil, followingRowContinues: false)
    private var captionInputs: CaptionInputs?
    private var itemInputs: ItemInputs?
    /// The messages `entries` were built from. The cache keeps the array, so
    /// the store can't mutate that storage in place: a change means new storage.
    private var messages: [Message] = []
    private var entries: [TimelineEntry] = [] {
        didSet { entriesRevision += 1 }
    }
    private var entriesRevision = 0
    /// Where each row starts in `messages`.
    private var rowStarts: [Int] = []
    /// Which rows a rescan of the messages can start at.
    private var rowStartsRun: [Bool] = []
    private var messagesByID: [Message.ID: Message] = [:]
    /// Whether two messages share an ID. Lookups then return the first, which
    /// only a full rebuild keeps track of.
    private var hasRepeatedIDs = false
    #if DEBUG
    private var partialUpdateCount = 0
    #endif
    private var items: [TimelineItem] = []
    /// The caption below the user's newest message, from the same inputs as
    /// the rows.
    private(set) var deliveryCaption: DeliveryCaption?
    /// Who has seen the newest message in a group, when someone else sent it.
    private(set) var newestSeenCaption: DeliveryIndicator?

    /// The rows for `messages`. `continuesIntoOutgoing` says whether the
    /// first optimistic row carries on the newest row's bubbles.
    func entries(
        for messages: [Message],
        firstUnreadID: String?,
        readReceipts: [ReadReceipt],
        groupMemberCount: Int?,
        quotedMessages: [Message.ID: Message],
        followingTypingSenderID: String?,
        isThread: Bool,
        continuesIntoOutgoing: Bool
    ) -> [TimelineEntry] {
        let storage = Self.storage(of: messages)
        let captionInputs = CaptionInputs(
            messagesStorage: storage,
            messageCount: messages.count,
            readReceipts: readReceipts,
            groupMemberCount: groupMemberCount
        )
        if captionInputs != self.captionInputs {
            newestSeenCaption = TimelineEntry.newestSeenCaption(
                in: messages,
                readReceipts: readReceipts,
                groupMemberCount: groupMemberCount
            )
            deliveryCaption = TimelineEntry.deliveryCaption(
                in: messages,
                readReceipts: readReceipts,
                groupMemberCount: groupMemberCount
            )
            self.captionInputs = captionInputs
        }
        // The newest row's sender typing again carries on its bubbles,
        // unless the caption of who has seen it sits between them.
        let typingContinues = followingTypingSenderID != nil
            && followingTypingSenderID == messages.last?.senderID
            && newestSeenCaption == nil
        let newestRowInputs = NewestRowInputs(
            followingTypingSenderID: followingTypingSenderID,
            followingRowContinues: continuesIntoOutgoing || typingContinues
        )
        let rowInputs = RowInputs(firstUnreadID: firstUnreadID, isThread: isThread, quotedMessages: quotedMessages)
        let newestRowChanged = newestRowInputs != self.newestRowInputs
        self.newestRowInputs = newestRowInputs
        if rowInputs != self.rowInputs {
            self.rowInputs = rowInputs
            rebuildAll(messages)
            return entries
        }
        if storage != Self.storage(of: self.messages) || messages.count != self.messages.count,
           !update(to: messages) {
            rebuildAll(messages)
            return entries
        }
        if newestRowChanged {
            rebuildNewestRow()
        }
        return entries
    }

    /// The timeline's rows: the last `entries` result with the rows around
    /// it. See `TimelineItem.items`.
    func items(
        outgoing: [OutgoingTimelineEntry],
        deliveryCaption: DeliveryIndicator?,
        deliveryCaptionRowID: Message.ID?,
        seenCaption: DeliveryIndicator?,
        typing: TypingBubble?,
        typingIsLeaving: Bool,
        messageRowIDs: [Message.ID: String]
    ) -> [TimelineItem] {
        let inputs = ItemInputs(
            entriesRevision: entriesRevision,
            outgoing: outgoing,
            deliveryCaption: deliveryCaption,
            deliveryCaptionRowID: deliveryCaptionRowID,
            seenCaption: seenCaption,
            typing: typing,
            typingIsLeaving: typingIsLeaving,
            messageRowIDs: messageRowIDs
        )
        if inputs != itemInputs {
            items = TimelineItem.items(
                messages: entries,
                outgoing: outgoing,
                deliveryCaption: deliveryCaption,
                deliveryCaptionRowID: deliveryCaptionRowID,
                seenCaption: seenCaption,
                typing: typing,
                typingIsLeaving: typingIsLeaving,
                messageRowIDs: messageRowIDs
            )
            itemInputs = inputs
        }
        return items
    }

    private func rebuildAll(_ messages: [Message]) {
        messagesByID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        hasRepeatedIDs = messagesByID.count != messages.count
        let scan = TimelineEntry.galleryRows(in: messages[...], firstUnreadID: rowInputs?.firstUnreadID)
        entries = entries(rows: scan.rows, building: scan.rows.indices)
        rowStarts = Self.starts(of: scan.rows, from: 0)
        rowStartsRun = scan.startsRun
        self.messages = messages
    }

    /// How far from the newest message a change can start and still
    /// rebuild only the rows below it.
    private static let partialUpdateDepth = 50

    /// Rebuilds the rows from just above the first changed message to the
    /// newest, when the change is among the newest messages. False when only
    /// rebuilding every row will do.
    private func update(to messages: [Message]) -> Bool {
        let old = self.messages
        guard !hasRepeatedIDs, !entries.isEmpty else { return false }
        let common = min(old.count, messages.count)
        var unchanged = 0
        while unchanged < common, old[unchanged] == messages[unchanged] {
            unchanged += 1
        }
        if unchanged == old.count, unchanged == messages.count {
            self.messages = messages
            return true
        }
        guard unchanged > 0, old.count - unchanged <= Self.partialUpdateDepth else { return false }

        // Rescan from the last row above the change that starts a run, as
        // the scan from the first message would have.
        var first = rowStarts.partitioningIndex { $0 >= unchanged } - 1
        while !rowStartsRun[first] {
            first -= 1
        }
        // The row above that one is rebuilt too, as its neighbour below may
        // have changed. The rows above it stay, unless one quotes a changed message.
        let kept = max(first - 1, 0)
        let changedIDs = Set(old[unchanged...].map(\.id) + messages[unchanged...].map(\.id))
        for index in 0..<kept where entries[index].quotes(anyOf: changedIDs) {
            return false
        }
        for message in old[unchanged...] {
            messagesByID[message.id] = nil
        }
        for message in messages[unchanged...] where messagesByID.updateValue(message, forKey: message.id) != nil {
            return false
        }

        let scan = TimelineEntry.galleryRows(in: messages[rowStarts[first]...], firstUnreadID: rowInputs?.firstUnreadID)
        var rows = kept > 0 ? [entries[kept - 1].messages] : []
        let rangeStart = rows.count
        var starts = Self.starts(of: scan.rows, from: rowStarts[first])
        var startsRun = scan.startsRun
        if kept < first {
            rows.append(entries[kept].messages)
            starts.insert(rowStarts[kept], at: 0)
            startsRun.insert(rowStartsRun[kept], at: 0)
        }
        rows += scan.rows
        entries.replaceSubrange(kept..., with: entries(rows: rows, building: rangeStart..<rows.count))
        rowStarts.replaceSubrange(kept..., with: starts)
        rowStartsRun.replaceSubrange(kept..., with: startsRun)
        self.messages = messages
        #if DEBUG
        partialUpdateCount += 1
        if partialUpdateCount.isMultiple(of: 16) {
            let fullScan = TimelineEntry.galleryRows(in: messages[...], firstUnreadID: rowInputs?.firstUnreadID)
            assert(
                entries == self.entries(rows: fullScan.rows, building: fullScan.rows.indices),
                "Rebuilding only the newest timeline rows diverged from rebuilding them all"
            )
        }
        #endif
        return true
    }

    /// Typing or an optimistic row below changed how the newest row ends.
    private func rebuildNewestRow() {
        guard let newest = entries.indices.last else { return }
        let rows = entries[max(newest - 1, 0)...newest].map(\.messages)
        entries[newest] = entries(rows: rows, building: (rows.count - 1)..<rows.count)[0]
    }

    private func entries(rows: [[Message]], building range: Range<Int>) -> [TimelineEntry] {
        TimelineEntry.entries(
            rows: rows,
            building: range,
            firstUnreadID: rowInputs?.firstUnreadID,
            followingTypingSenderID: newestRowInputs.followingTypingSenderID,
            isThread: rowInputs?.isThread ?? false,
            followingRowContinues: newestRowInputs.followingRowContinues,
            lookup: lookup
        )
    }

    private func lookup(_ id: Message.ID) -> Message? {
        messagesByID[id] ?? rowInputs?.quotedMessages[id]
    }

    private static func starts(of rows: [[Message]], from start: Int) -> [Int] {
        var next = start
        return rows.map { row in
            defer { next += row.count }
            return next
        }
    }

    private static func storage(of messages: [Message]) -> UnsafeRawPointer? {
        messages.withUnsafeBufferPointer { UnsafeRawPointer($0.baseAddress) }
    }
}

private extension TimelineEntry {
    func quotes(anyOf ids: Set<Message.ID>) -> Bool {
        message.linkedMessageID.map(ids.contains) == true
            || message.broadcastThreadRootID.map(ids.contains) == true
    }
}

private extension Array {
    /// The first index whose element satisfies `predicate`, which must hold
    /// for every element after it too.
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if predicate(self[mid]) {
                high = mid
            } else {
                low = mid + 1
            }
        }
        return low
    }
}
