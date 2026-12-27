import Foundation

/// A timeline without the server copies its optimistic rows still show.
/// The timeline view keys its row cache on the messages array's storage, so
/// a filter that builds a new array on every read would rebuild every row on
/// every body evaluation; this hands back the last filtered array while
/// its inputs are unchanged.
struct TimelineMessagesFilter {
    /// Kept so its storage can't be reused by a different array.
    private var source: [Message] = []
    private var hiddenIDs: Set<Message.ID> = []
    private var start = 0
    private var filtered: [Message] = []

    /// `source` without `hiddenIDs`, leaving the messages before `start` in place.
    mutating func messages(_ source: [Message], hiding hiddenIDs: Set<Message.ID>, from start: Int = 0) -> [Message] {
        guard !hiddenIDs.isEmpty else { return source }
        if Self.storage(of: source) != Self.storage(of: self.source) || source.count != self.source.count
            || hiddenIDs != self.hiddenIDs || start != self.start {
            filtered = Array(source[..<start]) + source[start...].filter { !hiddenIDs.contains($0.id) }
            self.source = source
            self.hiddenIDs = hiddenIDs
            self.start = start
        }
        return filtered
    }

    private static func storage(of messages: [Message]) -> UnsafeRawPointer? {
        messages.withUnsafeBufferPointer { UnsafeRawPointer($0.baseAddress) }
    }
}
