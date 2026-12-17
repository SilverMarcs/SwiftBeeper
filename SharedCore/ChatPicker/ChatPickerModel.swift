import Foundation
import Observation

/// The chats to send to, as the share sheet and Forward list them: recent
/// chats, or search results while searching, and the ones picked.
@MainActor
@Observable
final class ChatPickerModel {
    enum Phase {
        case loading
        case ready
        case failed(String)
    }

    private(set) var phase = Phase.loading
    private(set) var recentChats: [PickerChat] = []
    /// Nil while the search field is empty.
    private(set) var searchResults: [PickerChat]?
    var query = ""
    /// In the order they were picked; at most one unless several are allowed.
    private(set) var selectedChats: [PickerChat] = []
    /// The logo badging each login's chats, by account ID.
    private(set) var networkImageURLs: [String: String] = [:]

    @ObservationIgnored private let allowsMultipleSelection: Bool

    init(allowsMultipleSelection: Bool) {
        self.allowsMultipleSelection = allowsMultipleSelection
    }

    var visibleChats: [PickerChat] {
        searchResults ?? recentChats
    }

    /// Changes whenever a search should run: a new query once chats can load.
    var searchTrigger: String? {
        guard case .ready = phase else { return nil }
        return query
    }

    func isSelected(_ chat: PickerChat) -> Bool {
        selectedChats.contains { $0.id == chat.id }
    }

    func toggle(_ chat: PickerChat) {
        if let index = selectedChats.firstIndex(where: { $0.id == chat.id }) {
            selectedChats.remove(at: index)
        } else if allowsMultipleSelection {
            selectedChats.append(chat)
        } else {
            selectedChats = [chat]
        }
    }

    /// Lists recent chats. A suggested chat, such as the one picked from the
    /// share sheet's suggestions, is listed first and selected.
    func load(suggestedChatID: String? = nil) async {
        do {
            async let accounts = APIClient.pickerAccounts()
            recentChats = try await APIClient.recentPickerChats()
            // Without them the avatars only go unbadged.
            networkImageURLs = (try? await accounts)?.networkImageURLs ?? [:]
            await selectSuggestedChat(suggestedChatID)
            phase = .ready
        } catch {
            fail(error.localizedDescription)
        }
    }

    func fail(_ message: String) {
        phase = .failed(message)
    }

    /// Debounced, and cancelled by the next keystroke.
    func search() async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = nil
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(250))
            let results = try await APIClient.searchPickerChats(query)
            guard !Task.isCancelled else { return }
            searchResults = results
        } catch {
            guard !Task.isCancelled else { return }
            searchResults = []
        }
    }

    private func selectSuggestedChat(_ chatID: String?) async {
        guard let chatID else { return }
        var chat = recentChats.first { $0.id == chatID }
        if chat == nil {
            chat = try? await APIClient.pickerChat(id: chatID)
        }
        guard let chat else { return }
        recentChats = [chat] + recentChats.filter { $0.id != chat.id }
        selectedChats = [chat]
    }
}
