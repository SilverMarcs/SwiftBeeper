import CoreGraphics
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

    @ObservationIgnored private let allowsMultipleSelection: Bool
    /// Cleared by `stop()`, so loading an avatar doesn't reopen a store that
    /// was handed back.
    @ObservationIgnored private var isActive = true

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
        selectedChats.contains(chat)
    }

    func toggle(_ chat: PickerChat) {
        if let index = selectedChats.firstIndex(of: chat) {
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
            recentChats = try await APIClient.recentPickerChats()
            await selectSuggestedChat(suggestedChatID)
            phase = .ready
        } catch {
            fail(error.localizedDescription)
        }
    }

    func fail(_ message: String) {
        phase = .failed(message)
    }

    /// Stops loading avatars, once the picker is on its way out.
    func stop() {
        isActive = false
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

    /// Avatars come from the core's media cache, downloading what's missing.
    func avatar(for chat: PickerChat) async -> CGImage? {
        guard isActive, let source = chat.avatarURL,
              let file = try? await MatrixRuntime.shared.localAsset(source) else { return nil }
        return ImageThumbnail.make(contentsOf: file, maximumPixelSize: 120)
    }
}
