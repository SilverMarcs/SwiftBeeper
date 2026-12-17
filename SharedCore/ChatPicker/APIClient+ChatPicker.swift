import Foundation

extension APIClient {
    /// The app's sidebar: pinned chats, then the first page by activity.
    static func recentPickerChats() async throws -> [PickerChat] {
        let page: PickerChatPage = try await execute("list-chats", arguments: PickerChatQuery(query: nil))
        var seen = Set<String>()
        return ((page.pinned ?? []) + page.items).filter { seen.insert($0.id).inserted }
    }

    /// The same title search as the app's sidebar.
    static func searchPickerChats(_ query: String) async throws -> [PickerChat] {
        let page: PickerChatPage = try await execute("search-chats", arguments: PickerChatQuery(query: query))
        return page.items
    }

    /// One chat, which may be outside the first page.
    static func pickerChat(id: String) async throws -> PickerChat {
        struct Arguments: Encodable { let chatID: String }
        return try await execute("get-chat", arguments: Arguments(chatID: id))
    }

    /// Every login with its network's logo, from the local database alone.
    static func pickerAccounts() async throws -> [Account] {
        struct Response: Decodable { let accounts: [Account] }
        let response: Response = try await execute("list-accounts", arguments: EmptyArguments())
        return response.accounts
    }
}

/// The primary inbox across every account, as the app lists it by default.
private struct PickerChatQuery: Encodable {
    let query: String?
    let inbox = "primary"
    let accountIDs: [String] = []
}
