import Foundation

// MARK: - ScrobblingCredentialStore

/// Stores scrobbling service credentials in an owner-only file in the app's
/// sandbox container, `Application Support/Specto/scrobbling-credentials.json`.
///
/// They used to be in the login Keychain, which asked for the user's password
/// after every update of the ad-hoc signed releases (ADR-0058).
@MainActor
final class ScrobblingCredentialStore {
    private enum Key {
        static let lastFMSessionKey = "lastFMSessionKey"
        static let lastFMUsername = "lastFMUsername"
    }

    /// Where Specto 1.0.0 and 1.0.1 kept the credentials: generic passwords of this
    /// service, with accounts `<service>.<key>`.
    nonisolated static let legacyKeychainService = "com.czubaker.Specto"
    nonisolated static let legacyKeychainMigrationKey = "scrobblingCredentialsKeychainMigrationCompleted"

    private let fileURL: URL?
    private let logger = DiagnosticsLogger.scrobbling

    /// - Parameter fileURL: The credentials file. Tests pass a temporary one.
    init(fileURL: URL? = ScrobblingCredentialStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Specto", isDirectory: true)
            .appendingPathComponent("scrobbling-credentials.json")
    }

    // MARK: - Public API

    /// Saves the Last.fm session key.
    func saveLastFMSessionKey(_ sessionKey: String) throws {
        try ScrobblingCredentialsFile.set(sessionKey, for: Key.lastFMSessionKey, in: self.fileURL)
    }

    /// Retrieves the stored Last.fm session key, if any.
    func getLastFMSessionKey() -> String? {
        ScrobblingCredentialsFile.values(in: self.fileURL)[Key.lastFMSessionKey]
    }

    /// Saves the Last.fm username.
    func saveLastFMUsername(_ username: String) throws {
        try ScrobblingCredentialsFile.set(username, for: Key.lastFMUsername, in: self.fileURL)
    }

    /// Retrieves the stored Last.fm username, if any.
    func getLastFMUsername() -> String? {
        ScrobblingCredentialsFile.values(in: self.fileURL)[Key.lastFMUsername]
    }

    /// Removes all Last.fm credentials.
    func removeLastFMCredentials() {
        var values = ScrobblingCredentialsFile.values(in: self.fileURL)
        values[Key.lastFMSessionKey] = nil
        values[Key.lastFMUsername] = nil
        do {
            try ScrobblingCredentialsFile.write(values, to: self.fileURL)
        } catch {
            self.logger.error("Failed to remove Last.fm credentials: \(error.localizedDescription)")
        }
    }

    // MARK: - Legacy Keychain Items

    /// Moves the app's Last.fm credentials out of the Keychain of Specto 1.0.0 and
    /// 1.0.1, once, on a background thread: a read can wait on a password prompt.
    /// Calls `restore` when any arrived. Tests skip it, so they never take the
    /// developer's own items.
    static func migrateLegacyKeychainItems(thenRestore restore: @escaping @MainActor () -> Void) {
        guard !UITestConfig.isRunningUnitTests, !UITestConfig.isUITestMode else { return }
        Task {
            let didStore = await Task.detached(priority: .utility) {
                #if DEBUG
                    // Release builds read the same items, so a debug build copies them
                    // and leaves them for the release to move.
                    Self.migrateLegacyKeychainItems(to: Self.defaultFileURL, delete: { _, _ in true })
                #else
                    Self.migrateLegacyKeychainItems(to: Self.defaultFileURL)
                #endif
            }.value
            if didStore {
                restore()
            }
        }
    }

    /// Moves the items into `fileURL`; a value already in the file wins.
    /// Returns true when it stored any.
    @discardableResult
    nonisolated static func migrateLegacyKeychainItems(
        to fileURL: URL?,
        defaults: UserDefaults = .standard,
        read: (_ service: String, _ account: String) -> LegacyKeychainItem.ReadResult
            = LegacyKeychainItem.read(service:account:),
        delete: (_ service: String, _ account: String) -> Bool
            = LegacyKeychainItem.delete(service:account:)
    ) -> Bool {
        let service = Self.legacyKeychainService
        var didStore = false
        // The session key moves first: a username without it is no use.
        let items = [Key.lastFMSessionKey, Key.lastFMUsername].map { key in
            LegacyKeychainMigration.Item(service: service, account: "\(service).\(key)") { data in
                guard ScrobblingCredentialsFile.values(in: fileURL)[key] == nil else { return true }
                guard let value = String(data: data, encoding: .utf8) else { return false }
                do {
                    try ScrobblingCredentialsFile.set(value, for: key, in: fileURL)
                    didStore = true
                    return true
                } catch {
                    return false
                }
            }
        }
        LegacyKeychainMigration.runOnce(
            completionKey: Self.legacyKeychainMigrationKey,
            items: items,
            logger: DiagnosticsLogger.scrobbling,
            defaults: defaults,
            read: read,
            delete: delete
        )
        return didStore
    }
}

// MARK: - ScrobblingCredentialsFile

/// Reads and writes the credentials file from any thread.
private enum ScrobblingCredentialsFile {
    /// The stored values; empty when there's no file or it can't be read.
    static func values(in fileURL: URL?) -> [String: String] {
        guard let fileURL else { return [:] }
        do {
            guard let data = try OwnerOnlyFile.read(at: fileURL) else { return [:] }
            return try JSONDecoder().decode([String: String].self, from: data)
        } catch {
            DiagnosticsLogger.scrobbling.error("Failed to read scrobbling credentials: \(error.localizedDescription)")
            return [:]
        }
    }

    static func set(_ value: String, for key: String, in fileURL: URL?) throws {
        var values = Self.values(in: fileURL)
        values[key] = value
        try Self.write(values, to: fileURL)
    }

    static func write(_ values: [String: String], to fileURL: URL?) throws {
        guard let fileURL else { throw CocoaError(.fileNoSuchFile) }
        if values.isEmpty {
            try OwnerOnlyFile.remove(at: fileURL)
        } else {
            try OwnerOnlyFile.write(JSONEncoder().encode(values), to: fileURL)
        }
    }
}
