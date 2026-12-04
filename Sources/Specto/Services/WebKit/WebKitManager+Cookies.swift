import Foundation
import os
import WebKit

// MARK: - CookieArchiveWriteCoordinator

/// Tracks the last persisted archive so identical cookie backups can be skipped safely.
final class CookieArchiveWriteCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSavedArchiveData: Data?
    private var pendingArchiveData: Data?

    @discardableResult
    func beginSaveIfNeeded(_ data: Data) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }

        guard self.pendingArchiveData != data, self.lastSavedArchiveData != data else {
            return false
        }

        self.pendingArchiveData = data
        return true
    }

    func finishSave(_ data: Data, success: Bool) {
        self.lock.lock()
        defer { self.lock.unlock() }

        if self.pendingArchiveData == data {
            self.pendingArchiveData = nil
        }

        if success {
            self.lastSavedArchiveData = data
        }
    }

    func seedPersistedArchive(_ data: Data?) {
        self.lock.lock()
        defer { self.lock.unlock() }

        self.lastSavedArchiveData = data

        if data == nil || self.pendingArchiveData == data {
            self.pendingArchiveData = nil
        }
    }
}

// MARK: - CookieArchiveSaveResult

enum CookieArchiveSaveResult {
    case saved
    case alreadyCurrent
    case superseded
    case failed

    var isPersisted: Bool {
        self == .saved || self == .alreadyCurrent
    }
}

// MARK: - CookieArchiveLoadResult

enum CookieArchiveLoadResult: Equatable, Sendable {
    case data(Data)
    case notFound
    case failure
}

// MARK: - CookieRestorePolicyLoadResult

enum CookieRestorePolicyLoadResult: Equatable, Sendable {
    case allowed
    case denied
    case notFound
    case failure
}

// MARK: - CookieArchiveEncodingResult

enum CookieArchiveEncodingResult: Equatable, Sendable {
    case archive(data: Data, cookieCount: Int)
    case noPrimarySession
    case failure
}

// MARK: - AuthCookieStorage

/// Stores the auth cookie backup in a file in the app's sandbox container,
/// `Application Support/Specto/cookies.dat`, readable only by its owner.
///
/// The backup isn't in the login Keychain. Specto's releases are ad-hoc signed, so
/// the Keychain can't tell one build from the next by anything but its code hash,
/// and it asked for the user's password after every update. WebKit keeps the whole
/// cookie jar in the same container anyway, so the Keychain only protected a copy
/// of part of it (ADR-0058).
enum AuthCookieStorage {
    private static let logger = DiagnosticsLogger.webKit
    private static let writeCoordinator = CookieArchiveWriteCoordinator()

    /// Explicit YouTube/Google session-cookie allowlist used for native API auth.
    static let authCookieNames = Set([
        "SAPISID", "__Secure-3PAPISID", "__Secure-1PAPISID",
        "SID", "HSID", "SSID", "APISID",
        "LOGIN_INFO", "SIDCC",
        "__Secure-1PSID", "__Secure-3PSID",
        "__Secure-1PSIDCC", "__Secure-3PSIDCC",
        "__Secure-1PSIDTS", "__Secure-3PSIDTS",
    ])

    static let loginSessionCookieNames = authCookieNames.union([
        "LSID", "ACCOUNT_CHOOSER", "GAPS", "__Host-GAPS",
        "__Host-1PLSID", "__Host-3PLSID",
        "__Secure-1PLSID", "__Secure-3PLSID",
        "SMSV",
    ])

    static func isAllowedAuthCookieDomain(_ domain: String) -> Bool {
        let normalized = domain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .drop(while: { $0 == "." })
        guard !normalized.isEmpty else { return false }

        return ["youtube.com", "google.com"].contains { rootDomain in
            normalized == rootDomain || normalized.hasSuffix(".\(rootDomain)")
        }
    }

    static func isAuthCookie(_ cookie: HTTPCookie) -> Bool {
        self.authCookieNames.contains(cookie.name)
            && self.isAllowedAuthCookieDomain(cookie.domain)
    }

    /// Broader in-memory login-transaction boundary. These cookies are never
    /// written to the native API archive; they are captured only so a cancelled
    /// login can restore the complete Google/YouTube WebKit cookie jar.
    static func isLoginDomainCookie(_ cookie: HTTPCookie) -> Bool {
        self.isAllowedAuthCookieDomain(cookie.domain)
    }

    static func isLoginSessionCookie(_ cookie: HTTPCookie) -> Bool {
        self.loginSessionCookieNames.contains(cookie.name)
            && self.isAllowedAuthCookieDomain(cookie.domain)
    }

    static func isValidAuthCookie(_ cookie: HTTPCookie, now: Date = Date()) -> Bool {
        guard self.isAuthCookie(cookie) else { return false }
        if let expiresDate = cookie.expiresDate, expiresDate < now {
            return false
        }
        return true
    }

    /// Creates the serialized archive persisted by the active cookie backup store.
    static func makeArchiveResult(from cookies: [HTTPCookie]) -> CookieArchiveEncodingResult {
        self.makeArchiveResult(
            from: cookies,
            serializeCookie: { properties in
                try? NSKeyedArchiver.archivedData(
                    withRootObject: properties,
                    requiringSecureCoding: false
                )
            },
            serializeArchive: { cookieData in
                try? NSKeyedArchiver.archivedData(
                    withRootObject: cookieData as NSArray,
                    requiringSecureCoding: true
                )
            }
        )
    }

    static func makeArchiveResult(
        from cookies: [HTTPCookie],
        serializeCookie: ([String: Any]) -> Data?,
        serializeArchive: ([Data]) -> Data?
    ) -> CookieArchiveEncodingResult {
        let now = Date()
        let authCookies = cookies
            .filter { cookie in
                Self.isValidAuthCookie(cookie, now: now)
            }
            .sorted { lhs, rhs in
                let lhsKey = [lhs.domain.lowercased(), lhs.path, lhs.name]
                let rhsKey = [rhs.domain.lowercased(), rhs.path, rhs.name]
                return lhsKey.lexicographicallyPrecedes(rhsKey)
            }

        let youtubeCookies = WebKitManager.cookies(authCookies, matching: "youtube.com")
        let hasPrimarySession = youtubeCookies.contains { cookie in
            cookie.name == WebKitManager.authCookieName
                || cookie.name == WebKitManager.fallbackAuthCookieName
        }
        guard hasPrimarySession else { return .noPrimarySession }

        var cookieData: [Data] = []
        cookieData.reserveCapacity(authCookies.count)
        for cookie in authCookies {
            guard let properties = cookie.properties else {
                Self.logger.error("Cookie properties were unavailable during backup serialization")
                return .failure
            }
            var stringProperties: [String: Any] = [:]
            for (key, value) in properties {
                stringProperties[key.rawValue] = value
            }
            // Cookie properties contain Foundation value types. Secure coding is
            // enforced by the explicit class allowlist on the unarchive side.
            guard let data = serializeCookie(stringProperties) else {
                Self.logger.error("Failed to serialize a cookie for backup storage")
                return .failure
            }
            cookieData.append(data)
        }

        guard let data = serializeArchive(cookieData) else {
            Self.logger.error("Failed to serialize cookies for backup storage")
            return .failure
        }

        return .archive(data: data, cookieCount: cookieData.count)
    }

    /// Compatibility wrapper for callers that treat an absent session and an
    /// encoding failure identically without deleting the last persisted archive.
    static func makeArchiveData(from cookies: [HTTPCookie]) -> (data: Data, cookieCount: Int)? {
        guard case let .archive(data, cookieCount) = self.makeArchiveResult(from: cookies) else {
            return nil
        }
        return (data: data, cookieCount: cookieCount)
    }

    /// The backup file. Sandboxed builds resolve it inside their own container.
    static var archiveFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Specto", isDirectory: true)
            .appendingPathComponent("cookies.dat")
    }

    /// Saves an already-serialized cookie archive to the backup file.
    @discardableResult
    static func saveArchiveData(_ data: Data, cookieCount: Int) -> Bool {
        guard self.writeCoordinator.beginSaveIfNeeded(data) else {
            self.logger.debug("Skipping cookie save because archive is already saved or a write is in progress")
            return false
        }

        guard let fileURL = self.archiveFileURL else {
            self.logger.error("Cookie backup file location is unavailable")
            self.writeCoordinator.finishSave(data, success: false)
            return false
        }

        do {
            try OwnerOnlyFile.write(data, to: fileURL)
            self.writeCoordinator.finishSave(data, success: true)
            Self.logger.debug("Saved \(cookieCount) auth cookies to the cookie backup file")
            return true
        } catch {
            self.writeCoordinator.finishSave(data, success: false)
            Self.logger.error("Failed to save the cookie backup file: \(error.localizedDescription)")
            return false
        }
    }

    static func loadArchiveResult() -> CookieArchiveLoadResult {
        guard let fileURL = self.archiveFileURL else {
            self.logger.error("Cookie backup file location is unavailable")
            return .failure
        }

        do {
            guard let data = try OwnerOnlyFile.read(at: fileURL) else {
                self.writeCoordinator.seedPersistedArchive(nil)
                Self.logger.info("No cookie backup file (first run or signed out)")
                return .notFound
            }
            self.writeCoordinator.seedPersistedArchive(data)
            return .data(data)
        } catch {
            Self.logger.error("Failed to read the cookie backup file: \(error.localizedDescription)")
            return .failure
        }
    }

    /// Decodes cookies from a serialized archive created by `makeArchiveData(from:)`.
    static func decodeCookies(from archiveData: Data) -> [HTTPCookie] {
        guard let cookieDataArray = try? NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [NSArray.self, NSData.self],
            from: archiveData
        ) as? [Data]
        else {
            self.logger.error("Failed to decode cookie archive data")
            return []
        }

        let cookies = cookieDataArray.compactMap { cookieData -> HTTPCookie? in
            guard let stringProperties = try? NSKeyedUnarchiver.unarchivedObject(
                ofClasses: [NSDictionary.self, NSString.self, NSDate.self, NSNumber.self],
                from: cookieData
            ) as? [String: Any] else {
                return nil
            }

            var convertedProperties: [HTTPCookiePropertyKey: Any] = [:]
            for (key, value) in stringProperties {
                convertedProperties[HTTPCookiePropertyKey(key)] = value
            }
            return HTTPCookie(properties: convertedProperties)
        }

        if !cookies.isEmpty {
            Self.logger.info("Loaded \(cookies.count) auth cookies from cookie backup storage")
        }
        return cookies
    }

    static func isRestorableArchiveData(_ archiveData: Data) -> Bool {
        let cookies = self.decodeCookies(from: archiveData)
        guard case .snapshot = CookieArchiveVerificationState.make(from: cookies) else {
            return false
        }
        return true
    }

    /// Deletes the backup file.
    /// Returns true when no backup remains.
    @discardableResult
    static func deleteCookies() -> Bool {
        guard let fileURL = self.archiveFileURL else {
            self.logger.error("Cookie backup file location is unavailable")
            return false
        }

        do {
            try OwnerOnlyFile.remove(at: fileURL)
            self.writeCoordinator.seedPersistedArchive(nil)
            Self.logger.info("Deleted the cookie backup file")
            return true
        } catch {
            Self.logger.error("Failed to delete the cookie backup file: \(error.localizedDescription)")
            return false
        }
    }
}

// MARK: - CookieRestorePolicyStorage

/// Whether the backup may be restored, in a one-byte file next to it.
enum CookieRestorePolicyStorage {
    private static let logger = DiagnosticsLogger.webKit

    private static var fileURL: URL? {
        AuthCookieStorage.archiveFileURL?.appendingPathExtension("restore-policy")
    }

    static func loadResult() -> CookieRestorePolicyLoadResult {
        guard let url = self.fileURL else { return .failure }
        do {
            guard let data = try OwnerOnlyFile.read(at: url) else { return .notFound }
            return self.decode(data)
        } catch {
            self.logger.error("Failed to read cookie restore policy: \(error.localizedDescription)")
            return .failure
        }
    }

    static func decode(_ data: Data) -> CookieRestorePolicyLoadResult {
        guard data.count == 1, let byte = data.first else { return .failure }
        return switch byte {
        case 0:
            .denied
        case 1:
            .allowed
        default:
            .failure
        }
    }

    @discardableResult
    static func save(_ allowed: Bool) -> Bool {
        guard let url = self.fileURL else { return false }
        do {
            try OwnerOnlyFile.write(Data([allowed ? 1 : 0]), to: url)
            return true
        } catch {
            self.logger.error("Failed to persist cookie restore policy: \(error.localizedDescription)")
            return false
        }
    }
}

// MARK: - LegacyKeychainCookieMigration

/// Moves the cookie backup that Specto 1.0.0 and 1.0.1 kept in the login Keychain
/// into the backup files, once, and deletes the Keychain items.
///
/// Only release builds run it: debug builds kept their backup in a file already,
/// and the Keychain is shared, so a debug build would take the release's items.
enum LegacyKeychainCookieMigration {
    static let completionKey = "authCookieKeychainMigrationCompleted"

    private static let service = "com.czubaker.specto.auth-cookies"
    private static let archiveAccount = "youtube-music-cookies"
    private static let policyAccount = "youtube-music-cookies-restore-policy"

    static func runIfNeeded() {
        let generation = CookieArchiveRestorePolicy.generation
        LegacyKeychainMigration.runOnce(
            completionKey: self.completionKey,
            items: self.items(
                savePolicy: { allowed in
                    Self.storeUnlessSignedOut(since: generation) { CookieRestorePolicyStorage.save(allowed) }
                },
                saveArchive: { data in
                    Self.storeUnlessSignedOut(since: generation) {
                        AuthCookieStorage.saveArchiveData(data, cookieCount: 0)
                    }
                }
            ),
            logger: DiagnosticsLogger.webKit
        )
    }

    /// A read can wait on a password prompt while the app is in use. If the user
    /// signs out meanwhile, the item is dropped from the Keychain instead of being
    /// written back as a backup the sign-out already deleted.
    static func storeUnlessSignedOut(since generation: UInt64, _ write: () -> Bool) -> Bool {
        CookieArchiveRestorePolicy.performUnlessSignedOut(since: generation, write) ?? true
    }

    /// The restore policy moves first, so the archive never arrives without the
    /// policy that may deny restoring it (an interrupted login leaves it denied).
    /// The Keychain copies replace any files there: release builds wrote neither
    /// file before this migration, so a file found now is a stale one.
    static func items(
        savePolicy: @escaping (Bool) -> Bool,
        saveArchive: @escaping (Data) -> Bool
    ) -> [LegacyKeychainMigration.Item] {
        [
            LegacyKeychainMigration.Item(service: self.service, account: self.policyAccount) { data in
                switch CookieRestorePolicyStorage.decode(data) {
                case .allowed:
                    savePolicy(true)
                case .denied:
                    savePolicy(false)
                case .notFound, .failure:
                    false
                }
            },
            LegacyKeychainMigration.Item(service: self.service, account: self.archiveAccount) { data in
                saveArchive(data)
            },
        ]
    }
}
