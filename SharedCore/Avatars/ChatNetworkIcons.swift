import Foundation

/// Whether chat avatars in the chat list, the share sheet and Forward carry
/// their network's logo, such as WhatsApp's or Slack's, in the corner. On by
/// default, and kept in the app group for the share extension to read.
enum ChatNetworkIcons {
    static let storageKey = "showsNetworkIcons"

    static let store = MatrixStore.appGroup.flatMap(UserDefaults.init(suiteName:)) ?? .standard
}
