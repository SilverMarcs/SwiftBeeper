import Foundation
import Security

/// A generic password in the data protection keychain, in the access group the
/// app shares with its notification extension. Unlike the macOS login keychain,
/// whose items show a password dialog to any build signed differently from the
/// one that saved them, the data protection keychain never asks the user.
/// Development builds keep their own items, so they never read or delete the
/// release app's. On the Mac, an item still in the login keychain from an
/// earlier version moves over the first time it's read.
nonisolated struct KeychainItem: Sendable {
    let service: String
    let account: String

    init(service: String, account: String) {
        self.service = Self.isDevelopmentBuild ? service + ".debug" : service
        self.account = account
    }

    /// The stored data, or nil when nothing is saved.
    func load() throws -> Data? {
        if let data = try copyData(try query) { return data }
        #if os(macOS)
        return moveLegacyItem()
        #else
        return nil
        #endif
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
        #if os(macOS)
        // Otherwise the next load would move a leftover login keychain copy back.
        _ = Self.preventLegacyPrompts
        SecItemDelete(legacyQuery as CFDictionary)
        #endif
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

    private func copyData(_ query: [String: Any]) throws -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try Self.check(status)
        return item as? Data
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    #if DEBUG
    private static let isDevelopmentBuild = true
    #elseif os(macOS)
    private static let isDevelopmentBuild = isDevelopmentSigned
    #else
    private static let isDevelopmentBuild = false
    #endif

    #if os(macOS)
    /// On the Mac, `false` limits a query to the login keychain; without the
    /// key, a query matches items in both keychains, so deleting the old copy
    /// would also delete the new one.
    private var legacyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: false]
    }

    /// Copies the login keychain's item into the data protection keychain and
    /// removes the old one. The release app passes the old item's access list
    /// silently; any other build is refused at once instead of asking.
    private func moveLegacyItem() -> Data? {
        _ = Self.preventLegacyPrompts
        guard let data = try? copyData(legacyQuery) else { return nil }
        if (try? save(data)) != nil { SecItemDelete(legacyQuery as CFDictionary) }
        return data
    }

    /// Login keychain calls fail instead of showing a password or "allow access"
    /// dialog, which would block the calling thread until someone answers. This
    /// covers the whole process and stays off; nothing in Relay needs those
    /// dialogs. It's deprecated, but `kSecUseAuthenticationUIFail` doesn't stop
    /// these dialogs.
    private static let preventLegacyPrompts: Void = {
        SecKeychainSetUserInteractionAllowed(false)
    }()

    /// Whether a development certificate signed this copy, as it does every
    /// local build, including local Release builds; releases carry a Developer
    /// ID signature.
    private static let isDevelopmentSigned: Bool = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let certificates = (information as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first,
              let name = SecCertificateCopySubjectSummary(leaf) as String? else { return false }
        return name.hasPrefix("Apple Development:") || name.hasPrefix("Mac Developer:")
    }()
    #endif
}
