import Foundation

struct AccountCapabilities: Decodable, Equatable {
    /// Replies go into threads, as on Slack, ChatGPT Dots and Claude Duet.
    let threads: Bool?
    let threadBroadcasts: Bool?
}
