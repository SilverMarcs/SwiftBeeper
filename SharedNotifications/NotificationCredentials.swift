import Foundation

/// Only the app and its signed notification extension can read this item.
nonisolated enum NotificationCredentials {
    private static let item = KeychainItem(service: "Relay.notification-preview", account: "matrix")

    static func load() throws -> Data? {
        try item.load()
    }

    @concurrent
    static func save(_ data: Data) async throws {
        if (try? item.load()) == data { return }
        try item.save(data)
    }

    @concurrent
    static func remove() async throws {
        try item.remove()
    }
}
