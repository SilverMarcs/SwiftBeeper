import Foundation

/// A chat's first few members, as the core lists them.
struct PickerChatParticipants: Hashable, Decodable {
    let items: [PickerChatParticipant]
}
