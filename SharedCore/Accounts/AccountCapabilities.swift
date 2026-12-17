import Foundation

struct AccountCapabilities: Decodable, Equatable {
    /// Replies go into threads, as on Slack and ChatGPT Dots.
    let threads: Bool?
    let threadBroadcasts: Bool?
}
