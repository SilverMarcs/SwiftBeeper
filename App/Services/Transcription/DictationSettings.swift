import Foundation
import Security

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
        var data = try? item.load()
        #if os(macOS) && !DEBUG
        if data == nil { data = migrateLegacyKey() }
        #endif
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @concurrent
    private nonisolated static func store(_ key: String) async throws {
        if key.isEmpty { try item.remove() } else { try item.save(Data(key.utf8)) }
    }

    #if os(macOS) && !DEBUG
    /// Moves a key saved by Relay 0.2.18 or earlier from the file keychain into
    /// the data protection keychain. User interaction is off for the process
    /// meanwhile, so an item saved by a differently signed build fails here
    /// instead of showing a keychain password dialog.
    private nonisolated static func migrateLegacyKey() -> Data? {
        let legacy: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                     kSecAttrService as String: "com.SilverMarcs.Relay.dictation",
                                     kSecAttrAccount as String: "openai-api-key"]
        var interactionAllowed: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&interactionAllowed)
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(interactionAllowed.boolValue) }
        var result: CFTypeRef?
        let read = legacy.merging([kSecReturnData as String: true]) { _, new in new }
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              (try? item.save(data)) != nil else { return nil }
        SecItemDelete(legacy as CFDictionary)
        return data
    }
    #endif
}
