import Foundation
import os
import Testing
@testable import Specto

// MARK: - FakeKeychain

/// Stands in for the login Keychain, keyed by "service/account".
private final class FakeKeychain {
    var items: [String: LegacyKeychainItem.ReadResult] = [:]
    private(set) var reads: [String] = []
    private(set) var deletes: [String] = []
    var deleteResult = true

    func read(service: String, account: String) -> LegacyKeychainItem.ReadResult {
        let key = "\(service)/\(account)"
        self.reads.append(key)
        return self.items[key] ?? .notFound
    }

    func delete(service: String, account: String) -> Bool {
        let key = "\(service)/\(account)"
        self.deletes.append(key)
        if self.deleteResult {
            self.items[key] = nil
        }
        return self.deleteResult
    }
}

// MARK: - LegacyKeychainMigrationTests

@Suite(.tags(.service))
@MainActor
struct LegacyKeychainMigrationTests {
    private static let logger = Logger(subsystem: "com.czubaker.Specto.tests", category: "LegacyKeychainMigration")
    private static let completionKey = "migrationCompleted"

    private static func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "LegacyKeychainMigrationTests.\(UUID().uuidString)"))
    }

    private static func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("LegacyKeychainMigrationTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(name)
    }

    private static func run(
        _ items: [LegacyKeychainMigration.Item],
        keychain: FakeKeychain,
        defaults: UserDefaults
    ) {
        LegacyKeychainMigration.runOnce(
            completionKey: self.completionKey,
            items: items,
            logger: self.logger,
            defaults: defaults,
            read: keychain.read(service:account:),
            delete: keychain.delete(service:account:)
        )
    }

    // MARK: - Run Once

    @Test("Moves each item, deletes it from the Keychain, and never reads again")
    func movesItemsOnce() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = ["svc/a": .data(Data([1])), "svc/b": .data(Data([2]))]
        var imported: [Data] = []
        let items = ["a", "b"].map { account in
            LegacyKeychainMigration.Item(service: "svc", account: account) { data in
                imported.append(data)
                return true
            }
        }

        Self.run(items, keychain: keychain, defaults: defaults)
        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(imported == [Data([1]), Data([2])])
        #expect(keychain.reads == ["svc/a", "svc/b"])
        #expect(keychain.deletes == ["svc/a", "svc/b"])
        #expect(keychain.items.isEmpty)
        #expect(defaults.bool(forKey: Self.completionKey))
    }

    @Test("Items that aren't there are skipped without a delete")
    func skipsMissingItems() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = ["svc/b": .data(Data([2]))]
        var imported: [Data] = []
        let items = ["a", "b"].map { account in
            LegacyKeychainMigration.Item(service: "svc", account: account) { data in
                imported.append(data)
                return true
            }
        }

        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(imported == [Data([2])])
        #expect(keychain.deletes == ["svc/b"])
    }

    @Test("A denied read stops the later items and is never asked again")
    func deniedReadStopsAndDoesNotRepeat() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = ["svc/a": .failure(-128), "svc/b": .data(Data([2]))]
        var imported: [Data] = []
        let items = ["a", "b"].map { account in
            LegacyKeychainMigration.Item(service: "svc", account: account) { data in
                imported.append(data)
                return true
            }
        }

        Self.run(items, keychain: keychain, defaults: defaults)
        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(imported.isEmpty)
        #expect(keychain.reads == ["svc/a"])
        #expect(keychain.deletes.isEmpty)
        #expect(defaults.bool(forKey: Self.completionKey))
    }

    @Test("An item that can't be stored stays in the Keychain and stops the later items")
    func failedImportKeepsItem() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = ["svc/a": .data(Data([1])), "svc/b": .data(Data([2]))]
        let items = ["a", "b"].map { account in
            LegacyKeychainMigration.Item(service: "svc", account: account) { _ in false }
        }

        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(keychain.reads == ["svc/a"])
        #expect(keychain.deletes.isEmpty)
        #expect(keychain.items.count == 2)
    }

    // MARK: - Cookie Backup Items

    @Test("The cookie migration moves the restore policy before the archive")
    func cookieItemsMovePolicyFirst() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = [
            "com.czubaker.specto.auth-cookies/youtube-music-cookies-restore-policy": .data(Data([0])),
            "com.czubaker.specto.auth-cookies/youtube-music-cookies": .data(Data([0x42])),
        ]
        var savedPolicy: Bool?
        var savedArchive: Data?
        let items = LegacyKeychainCookieMigration.items(
            savePolicy: { savedPolicy = $0
                return true
            },
            saveArchive: { savedArchive = $0
                return true
            }
        )

        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(keychain.reads == [
            "com.czubaker.specto.auth-cookies/youtube-music-cookies-restore-policy",
            "com.czubaker.specto.auth-cookies/youtube-music-cookies",
        ])
        #expect(savedPolicy == false)
        #expect(savedArchive == Data([0x42]))
        #expect(keychain.items.isEmpty)
    }

    @Test("An unreadable restore policy keeps the archive in the Keychain")
    func unreadablePolicyKeepsArchive() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = [
            "com.czubaker.specto.auth-cookies/youtube-music-cookies-restore-policy": .failure(-25293),
            "com.czubaker.specto.auth-cookies/youtube-music-cookies": .data(Data([0x42])),
        ]
        var savedArchive: Data?
        let items = LegacyKeychainCookieMigration.items(
            savePolicy: { _ in true },
            saveArchive: { savedArchive = $0
                return true
            }
        )

        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(savedArchive == nil)
        #expect(keychain.deletes.isEmpty)
    }

    @Test("An allowed restore policy moves as allowed")
    func allowedPolicyMovesAsAllowed() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = [
            "com.czubaker.specto.auth-cookies/youtube-music-cookies-restore-policy": .data(Data([1])),
        ]
        var savedPolicy: Bool?
        let items = LegacyKeychainCookieMigration.items(
            savePolicy: { savedPolicy = $0
                return true
            },
            saveArchive: { _ in true }
        )

        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(savedPolicy == true)
        #expect(keychain.items.isEmpty)
    }

    @Test("A malformed restore policy keeps both cookie items in the Keychain")
    func malformedPolicyKeepsItems() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = [
            "com.czubaker.specto.auth-cookies/youtube-music-cookies-restore-policy": .data(Data([7])),
            "com.czubaker.specto.auth-cookies/youtube-music-cookies": .data(Data([0x42])),
        ]
        let items = LegacyKeychainCookieMigration.items(
            savePolicy: { _ in true },
            saveArchive: { _ in true }
        )

        Self.run(items, keychain: keychain, defaults: defaults)

        #expect(keychain.deletes.isEmpty)
        #expect(keychain.items.count == 2)
    }

    @Test("Cookie items read after a sign-out are dropped, not written back")
    func cookieItemsAfterSignOutAreDropped() {
        let generation = CookieArchiveRestorePolicy.generation
        _ = CookieArchiveRestorePolicy.invalidateAndAdvanceGeneration()
        var didWrite = false

        let deletesItem = LegacyKeychainCookieMigration.storeUnlessSignedOut(since: generation) {
            didWrite = true
            return true
        }

        #expect(deletesItem)
        #expect(!didWrite)
    }

    @Test("Cookie items are written while no sign-out happened")
    func cookieItemsWithoutSignOutAreWritten() {
        let generation = CookieArchiveRestorePolicy.generation
        var didWrite = false

        let stored = LegacyKeychainCookieMigration.storeUnlessSignedOut(since: generation) {
            didWrite = true
            return false
        }

        #expect(didWrite)
        #expect(!stored)
    }

    // MARK: - Scrobbling Credentials

    @Test("Last.fm credentials move from the Keychain into the credentials file")
    func lastFMCredentialsMoveToFile() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = [
            "com.czubaker.Specto/com.czubaker.Specto.lastFMSessionKey": .data(Data("mock-session-key".utf8)),
            "com.czubaker.Specto/com.czubaker.Specto.lastFMUsername": .data(Data("testuser".utf8)),
        ]
        let fileURL = Self.temporaryURL("credentials.json")
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
        let store = ScrobblingCredentialStore(fileURL: fileURL)

        let didStore = ScrobblingCredentialStore.migrateLegacyKeychainItems(
            to: fileURL,
            defaults: defaults,
            read: keychain.read(service:account:),
            delete: keychain.delete(service:account:)
        )

        #expect(didStore)
        #expect(store.getLastFMSessionKey() == "mock-session-key")
        #expect(store.getLastFMUsername() == "testuser")
        #expect(keychain.items.isEmpty)
        #expect(ScrobblingCredentialStore(fileURL: fileURL).getLastFMUsername() == "testuser")
        #expect(defaults.bool(forKey: ScrobblingCredentialStore.legacyKeychainMigrationKey))
    }

    @Test("A Last.fm session saved in the file isn't replaced by the Keychain copy")
    func lastFMFileWins() throws {
        let defaults = try Self.makeDefaults()
        let keychain = FakeKeychain()
        keychain.items = [
            "com.czubaker.Specto/com.czubaker.Specto.lastFMSessionKey": .data(Data("old-session-key".utf8)),
        ]
        let fileURL = Self.temporaryURL("credentials.json")
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
        let store = ScrobblingCredentialStore(fileURL: fileURL)
        try store.saveLastFMSessionKey("mock-session-key")

        let didStore = ScrobblingCredentialStore.migrateLegacyKeychainItems(
            to: fileURL,
            defaults: defaults,
            read: keychain.read(service:account:),
            delete: keychain.delete(service:account:)
        )

        #expect(!didStore)
        #expect(store.getLastFMSessionKey() == "mock-session-key")
        #expect(keychain.items.isEmpty)
    }

    // MARK: - Files

    @Test("Credential files are readable only by their owner")
    func credentialFilesAreOwnerOnly() throws {
        let fileURL = Self.temporaryURL("credentials.json")
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
        let store = ScrobblingCredentialStore(fileURL: fileURL)

        try store.saveLastFMSessionKey("mock-session-key")

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test("Removing the Last.fm credentials deletes the file")
    func removingCredentialsDeletesFile() throws {
        let fileURL = Self.temporaryURL("credentials.json")
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
        let store = ScrobblingCredentialStore(fileURL: fileURL)
        try store.saveLastFMSessionKey("mock-session-key")
        try store.saveLastFMUsername("testuser")

        store.removeLastFMCredentials()

        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(store.getLastFMSessionKey() == nil)
    }

    @Test("Owner-only files read back, report a missing file, and delete idempotently")
    func ownerOnlyFileRoundTrip() throws {
        let fileURL = Self.temporaryURL("cookies.dat")
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        #expect(try OwnerOnlyFile.read(at: fileURL) == nil)
        try OwnerOnlyFile.write(Data([0x42]), to: fileURL)
        #expect(try OwnerOnlyFile.read(at: fileURL) == Data([0x42]))
        try OwnerOnlyFile.remove(at: fileURL)
        try OwnerOnlyFile.remove(at: fileURL)
        #expect(try OwnerOnlyFile.read(at: fileURL) == nil)
    }
}
