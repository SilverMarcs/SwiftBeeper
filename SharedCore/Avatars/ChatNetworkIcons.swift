import Foundation

/// Whether chat avatars in the chat list, the share sheet and Forward carry
/// their network's logo, such as WhatsApp's or Slack's, in the corner. On by
/// default, and kept in the app group for the share extension to read.
enum ChatNetworkIcons {
    static let storageKey = "showsNetworkIcons"

    static let store = MatrixStore.appGroup.flatMap(UserDefaults.init(suiteName:)) ?? .standard

    /// Moves a choice made in an earlier build, which kept it in the app's own
    /// defaults.
    static func migrate() {
        guard store != .standard, let choice = UserDefaults.standard.object(forKey: storageKey) else { return }
        store.set(choice, forKey: storageKey)
        UserDefaults.standard.removeObject(forKey: storageKey)
    }
}
