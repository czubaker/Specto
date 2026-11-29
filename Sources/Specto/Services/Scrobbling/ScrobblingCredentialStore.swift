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
    private static let legacyKeychainService = "com.czubaker.Specto"
    static let legacyKeychainMigrationKey = "scrobblingCredentialsKeychainMigrationCompleted"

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

    /// The app's store. First moves the credentials that Specto 1.0.0 or 1.0.1
    /// kept in the Keychain into the file, once, except under tests, which must
    /// leave the developer's own items alone.
    static func live() -> ScrobblingCredentialStore {
        let store = ScrobblingCredentialStore()
        if !UITestConfig.isRunningUnitTests, !UITestConfig.isUITestMode {
            store.migrateLegacyKeychainItems()
        }
        return store
    }

    // MARK: - Public API

    /// Saves the Last.fm session key.
    func saveLastFMSessionKey(_ sessionKey: String) throws {
        try self.set(sessionKey, for: Key.lastFMSessionKey)
    }

    /// Retrieves the stored Last.fm session key, if any.
    func getLastFMSessionKey() -> String? {
        self.values()[Key.lastFMSessionKey]
    }

    /// Saves the Last.fm username.
    func saveLastFMUsername(_ username: String) throws {
        try self.set(username, for: Key.lastFMUsername)
    }

    /// Retrieves the stored Last.fm username, if any.
    func getLastFMUsername() -> String? {
        self.values()[Key.lastFMUsername]
    }

    /// Removes all Last.fm credentials.
    func removeLastFMCredentials() {
        var values = self.values()
        values[Key.lastFMSessionKey] = nil
        values[Key.lastFMUsername] = nil
        do {
            try self.write(values)
        } catch {
            self.logger.error("Failed to remove Last.fm credentials: \(error.localizedDescription)")
        }
    }

    // MARK: - Legacy Keychain Items

    /// Moves the Keychain items of Specto 1.0.0 and 1.0.1 into the file, once.
    /// Debug builds run it too: they read the same Keychain items.
    func migrateLegacyKeychainItems(
        defaults: UserDefaults = .standard,
        read: (_ service: String, _ account: String) -> LegacyKeychainItem.ReadResult
            = LegacyKeychainItem.read(service:account:),
        delete: (_ service: String, _ account: String) -> Bool
            = LegacyKeychainItem.delete(service:account:)
    ) {
        let service = Self.legacyKeychainService
        // The session key moves first: a username without it is no use.
        let items = [Key.lastFMSessionKey, Key.lastFMUsername].map { key in
            LegacyKeychainMigration.Item(service: service, account: "\(service).\(key)") { data in
                guard self.values()[key] == nil else { return true }
                guard let value = String(data: data, encoding: .utf8) else { return false }
                do {
                    try self.set(value, for: key)
                    return true
                } catch {
                    return false
                }
            }
        }
        LegacyKeychainMigration.runOnce(
            completionKey: Self.legacyKeychainMigrationKey,
            items: items,
            logger: self.logger,
            defaults: defaults,
            read: read,
            delete: delete
        )
    }

    // MARK: - File

    /// The stored values; empty when there's no file or it can't be read.
    private func values() -> [String: String] {
        guard let fileURL = self.fileURL else { return [:] }
        do {
            guard let data = try OwnerOnlyFile.read(at: fileURL) else { return [:] }
            return try JSONDecoder().decode([String: String].self, from: data)
        } catch {
            self.logger.error("Failed to read scrobbling credentials: \(error.localizedDescription)")
            return [:]
        }
    }

    private func set(_ value: String, for key: String) throws {
        var values = self.values()
        values[key] = value
        try self.write(values)
    }

    private func write(_ values: [String: String]) throws {
        guard let fileURL = self.fileURL else { throw CocoaError(.fileNoSuchFile) }
        if values.isEmpty {
            try OwnerOnlyFile.remove(at: fileURL)
        } else {
            try OwnerOnlyFile.write(JSONEncoder().encode(values), to: fileURL)
        }
    }
}
