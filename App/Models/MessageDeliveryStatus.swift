import Foundation

/// A bridge's latest report on an outgoing message.
enum MessageDeliveryStatus: String, Codable, Sendable {
    /// The bridge handed it to the network, or the user sent it in the
    /// network's own app.
    case sent
    /// The recipient's device confirmed it. Only direct chats on networks
    /// with delivery receipts, such as WhatsApp, report this.
    case delivered
    /// The network didn't take it.
    case failed
}
