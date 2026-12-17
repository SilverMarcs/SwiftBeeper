import Foundation

/// Replies a message offers to pick one from, as Claude Duet does under its
/// messages. The core drops them once they expire.
struct SuggestedReplies: Codable, Equatable, Sendable {
    /// The poll behind them; picking a reply votes on it.
    let pollID: String
    let options: [SuggestedReply]
    /// The option the user picked; nil before they do.
    let pickedID: String?
}

struct SuggestedReply: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let text: String
}
