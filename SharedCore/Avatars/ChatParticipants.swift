import Foundation

struct ChatParticipants: Codable, Equatable, Sendable {
    let items: [ChatParticipant]
    let hasMore: Bool?
    let total: Int?
}
