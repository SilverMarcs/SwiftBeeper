import Foundation

/// The app is the only writer. Atomic replacement lets the extension read
/// fresh state even while the app is being suspended, without opening Matrix.
nonisolated struct NotificationFilter: Sendable {
    static let shared: NotificationFilter = {
        let group = Bundle.main.object(forInfoDictionaryKey: "RelayAppGroup") as? String
        let container = group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        return NotificationFilter(directory: container, development: KeychainItem.isDevelopmentBuild)
    }()

    let directory: URL?
    var development = false

    private func file(_ name: String) throws -> URL {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        let prefix = development ? "notifications-debug" : "notifications"
        return directory.appending(path: "\(prefix)-\(name).json")
    }

    struct Artwork: Codable, Sendable {
        let icon: String?
        let discordServer: String?
        let slackWorkspace: String?
    }

    func saveRooms(_ preferences: Data) throws {
        struct Preferences: Decodable {
            let rooms: [String: Int64]
            let artwork: [String: Artwork]?
        }
        let snapshot = try JSONDecoder().decode(Preferences.self, from: preferences)
        try JSONEncoder().encode(snapshot.rooms).write(to: file("rooms"), options: .atomic)
        // Optional artwork must not block push registration.
        try? JSONEncoder().encode(snapshot.artwork ?? [:]).write(to: file("icons"), options: .atomic)
    }

    func artwork(for roomID: String) -> Artwork? {
        guard let data = try? Data(contentsOf: file("icons")) else { return nil }
        let decoder = JSONDecoder()
        if let artwork = try? decoder.decode([String: Artwork].self, from: data) {
            return artwork[roomID]
        }
        // A push can arrive after an update, before the app refreshes its Slack icons.
        guard let icon = try? decoder.decode([String: String].self, from: data)[roomID] else { return nil }
        return Artwork(icon: icon, discordServer: nil, slackWorkspace: nil)
    }

    func saveSeen(_ expiries: [String: Int64]) throws {
        try JSONEncoder().encode(expiries).write(to: file("seen"), options: .atomic)
    }

    func clear() {
        for name in ["rooms", "seen", "icons"] {
            try? FileManager.default.removeItem(at: file(name))
        }
    }

    private func contains(_ id: String, in name: String) -> Bool {
        guard !id.isEmpty, let data = try? Data(contentsOf: file(name)),
              let expiries = try? JSONDecoder().decode([String: Int64].self, from: data),
              let until = expiries[id] else { return false }
        return until < 0 || until > Int64(Date.now.timeIntervalSince1970 * 1000)
    }

    func hasSeen(_ info: [AnyHashable: Any]) -> Bool {
        // A reaction's messageID points to the reply target after decryption.
        let eventID = info["originalEventID"] as? String ?? info["messageID"] as? String
        return contains(eventID ?? "", in: "seen")
    }

    func blocksRoom(_ info: [AnyHashable: Any]) -> Bool {
        guard info["isMention"] as? Bool != true, info["isFollowedThread"] as? Bool != true,
              let roomID = info["chatID"] as? String else { return false }
        return contains(roomID, in: "rooms")
    }
}
