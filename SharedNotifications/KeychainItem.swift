import Foundation
import Security

/// A generic password in the data protection keychain, in the access group the
/// app shares with its notification extension. Unlike the macOS file keychain,
/// whose items show a password dialog to any build signed differently from the
/// one that saved them, the data protection keychain never asks the user.
/// Debug builds keep their own items, so development runs never read or delete
/// the release app's.
nonisolated struct KeychainItem: Sendable {
    let service: String
    let account: String

    init(service: String, account: String) {
        #if DEBUG
        self.service = service + ".debug"
        #else
        self.service = service
        #endif
        self.account = account
    }

    /// The stored data, or nil when nothing is saved.
    func load() throws -> Data? {
        var query = try query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try Self.check(status)
        return item as? Data
    }

    func save(_ data: Data) throws {
        let query = try query
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            try Self.check(SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil))
        } else {
            try Self.check(status)
        }
    }

    func remove() throws {
        let status = SecItemDelete(try query as CFDictionary)
        if status != errSecItemNotFound { try Self.check(status) }
    }

    private var query: [String: Any] {
        get throws {
            guard let group = Bundle.main.object(forInfoDictionaryKey: "RelayKeychainGroup") as? String,
                  !group.isEmpty else { throw CocoaError(.coderValueNotFound) }
            return [kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account,
                    kSecUseDataProtectionKeychain as String: true,
                    kSecAttrAccessGroup as String: group]
        }
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
