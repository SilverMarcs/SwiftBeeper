import Foundation

/// The last derived message rows of a timeline. `ChatTimelineView`'s body also
/// runs for typing, the outbox, loading state and the composer, and rebuilding
/// every row from all loaded messages each time grows with history; this hands
/// back the previous rows while their inputs are unchanged. When messages
/// change, it rebuilds only the rows around the change, since a row depends
/// only on the rows beside it and on the messages it quotes.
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
    /// How many rows quote each message, above the reply or as a thread's root.
    private var quoteCounts: [Message.ID: Int] = [:]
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
        isThread: Bool = false,
        continuesIntoOutgoing: Bool = false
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
        quoteCounts = [:]
        countQuotes(in: entries[...], by: 1)
        self.messages = messages
    }

    /// Rebuilds the rows from just above the first changed message to where
    /// the rows match the previous ones again. False when only rebuilding
    /// every row will do.
    private func update(to messages: [Message]) -> Bool {
        let old = self.messages
        guard !hasRepeatedIDs, !entries.isEmpty, !messages.isEmpty else { return false }
        let common = min(old.count, messages.count)
        var prefix = 0
        while prefix < common, old[prefix] == messages[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < common - prefix, old[old.count - 1 - suffix] == messages[messages.count - 1 - suffix] {
            suffix += 1
        }
        let removed = old[prefix..<(old.count - suffix)]
        let inserted = messages[prefix..<(messages.count - suffix)]
        self.messages = messages
        guard !removed.isEmpty || !inserted.isEmpty else { return true }

        for message in removed {
            messagesByID[message.id] = nil
        }
        for message in inserted where messagesByID.updateValue(message, forKey: message.id) != nil {
            return false
        }

        // Rescan from the last row before the change that starts a run, as
        // the scan from the start would have.
        var first = max(rowStarts.partitioningIndex { $0 >= prefix } - 1, 0)
        while !rowStartsRun[first] {
            first -= 1
        }
        let shift = messages.count - old.count
        let unchangedFrom = messages.count - suffix
        let scan = TimelineEntry.galleryRows(
            in: messages[rowStarts[first]...],
            firstUnreadID: rowInputs?.firstUnreadID
        ) { index in
            // Once a run starts on the unchanged tail where one started
            // before, every row from there on is as before.
            index >= unchangedFrom && self.row(startingRunAt: index - shift) != nil
        }
        let rejoined = scan.end < messages.count ? row(startingRunAt: scan.end - shift) : nil

        // The row above the rescan's first, whose neighbour below may have
        // changed, through the first row as before, whose neighbour above may have.
        let lower = max(first - 1, 0)
        let upper = rejoined.map { $0 + 1 } ?? entries.count
        var rows: [[Message]] = lower > 0 ? [entries[lower - 1].messages] : []
        let rangeStart = rows.count
        if lower < first {
            rows.append(entries[lower].messages)
        }
        rows += scan.rows
        if let rejoined {
            rows.append(entries[rejoined].messages)
        }
        let rangeEnd = rows.count
        if upper < entries.count {
            rows.append(entries[upper].messages)
        }
        let rebuilt = entries(rows: rows, building: rangeStart..<rangeEnd)

        var starts = lower < first ? [rowStarts[lower]] : []
        starts += Self.starts(of: scan.rows, from: rowStarts[first])
        var startsRun = lower < first ? [rowStartsRun[lower]] : []
        startsRun += scan.startsRun
        if rejoined != nil {
            starts.append(scan.end)
            startsRun.append(true)
        }
        countQuotes(in: entries[lower..<upper], by: -1)
        entries.replaceSubrange(lower..<upper, with: rebuilt)
        countQuotes(in: rebuilt[...], by: 1)
        rowStarts.replaceSubrange(lower..<upper, with: starts)
        rowStartsRun.replaceSubrange(lower..<upper, with: startsRun)
        if shift != 0 {
            for index in (lower + starts.count)..<rowStarts.count {
                rowStarts[index] += shift
            }
        }

        // Rows outside the rebuilt ones can quote a changed message.
        let changedIDs = Set(removed.map(\.id) + inserted.map(\.id))
        if changedIDs.contains(where: { quoteCounts[$0] != nil }) {
            let rebuiltRows = lower..<(lower + rebuilt.count)
            for index in entries.indices where !rebuiltRows.contains(index)
                && entries[index].quotes(anyOf: changedIDs) {
                entries[index] = entries[index].resolvingQuotes(with: lookup)
            }
        }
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

    /// The row that starts a run at `messageIndex` in `messages` as they were.
    private func row(startingRunAt messageIndex: Int) -> Int? {
        let row = rowStarts.partitioningIndex { $0 >= messageIndex }
        guard row < rowStarts.count, rowStarts[row] == messageIndex, rowStartsRun[row] else { return nil }
        return row
    }

    private func countQuotes(in entries: ArraySlice<TimelineEntry>, by change: Int) {
        func count(_ id: Message.ID?) {
            guard let id else { return }
            let count = quoteCounts[id, default: 0] + change
            quoteCounts[id] = count == 0 ? nil : count
        }
        for index in entries.indices {
            count(entries[index].message.linkedMessageID)
            count(entries[index].message.broadcastThreadRootID)
        }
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

    func resolvingQuotes(with lookup: (Message.ID) -> Message?) -> TimelineEntry {
        TimelineEntry(
            message: message,
            galleryMessages: galleryMessages,
            showsTimestamp: showsTimestamp,
            isFirstInGroup: isFirstInGroup,
            isLastInGroup: isLastInGroup,
            startsSenderRun: startsSenderRun,
            bubbleJoins: bubbleJoins,
            linkedMessage: message.linkedMessageID.flatMap(lookup),
            threadRoot: message.broadcastThreadRootID.flatMap(lookup)
        )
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
