import Foundation

@MainActor
@Observable
final class DictationSettings {
    private(set) var apiKey = ""
    var error: String?
    var isEnabled: Bool { !apiKey.isEmpty }

    @ObservationIgnored private var loading: Task<Void, Never>?
    private nonisolated static let item = KeychainItem(service: "com.SilverMarcs.Relay.dictation", account: "openai-api-key")

    /// Reads the key in the background, so launch never waits on the keychain.
    init() {
        loading = Task { [weak self] in
            let key = await Self.loadKey()
            self?.apiKey = key
        }
    }

    func save(_ value: String) async {
        await loading?.value
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await Self.store(key)
            apiKey = key
            error = nil
        } catch {
            self.error = "Couldn’t save the API key in Keychain (\((error as NSError).code))."
        }
    }

    @concurrent
    private nonisolated static func loadKey() async -> String {
        (try? item.load()).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @concurrent
    private nonisolated static func store(_ key: String) async throws {
        if key.isEmpty { try item.remove() } else { try item.save(Data(key.utf8)) }
    }
}
