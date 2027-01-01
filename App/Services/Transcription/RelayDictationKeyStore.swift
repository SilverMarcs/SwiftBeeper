import Foundation
import SwiftDictationUI

/// Keeps dictation keys where Relay always has: its shared keychain group,
/// with development builds' keys apart from the release app's.
nonisolated struct RelayDictationKeyStore: DictationKeyStore {
    private func item(for provider: TranscriptionProvider) -> KeychainItem {
        KeychainItem(
            service: "com.SilverMarcs.Relay.dictation",
            account: KeychainDictationKeyStore.account(for: provider)
        )
    }

    @concurrent
    func key(for provider: TranscriptionProvider) async -> String {
        (try? item(for: provider).load()).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @concurrent
    func setKey(_ key: String, for provider: TranscriptionProvider) async throws {
        let item = item(for: provider)
        do {
            if key.isEmpty { try item.remove() } else { try item.save(Data(key.utf8)) }
        } catch {
            throw DictationError("Couldn’t save the API key in Keychain (\((error as NSError).code)).")
        }
    }
}
