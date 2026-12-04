import Foundation

/// A `list-chats` or `search-chats` result. Only the first unfiltered page
/// carries pinned chats.
struct PickerChatPage: Decodable {
    let items: [PickerChat]
    let pinned: [PickerChat]?
}
