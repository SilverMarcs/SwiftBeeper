import Foundation

/// Where the Matrix core keeps its database and media cache. The store lives in
/// the app group so the share extension can open it whenever the app has it
/// closed.
nonisolated enum MatrixStore {
    /// macOS uses the team-prefixed form, which needs no provisioning profile
    /// entry; iOS requires the `group.` form.
    static var appGroup: String? {
        Bundle.main.object(forInfoDictionaryKey: "RelayAppGroup") as? String
    }

    /// The store's directory, resolved once per process.
    static let directory = resolveDirectory()

    /// Whether the store holds a database. The share extension never creates
    /// one: without it, the extension reports that nobody is signed in.
    static var hasDatabase: Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: "data/gomuks.db").path)
    }

    /// The app group's store, or the app's own container when the app group
    /// is unavailable.
    private static func resolveDirectory() -> URL {
        guard let appGroup, !appGroup.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            return URL.applicationSupportDirectory
                .appending(path: "com.SilverMarcs.Relay/matrix", directoryHint: .isDirectory)
        }
        return container.appending(path: "matrix", directoryHint: .isDirectory)
    }
}
