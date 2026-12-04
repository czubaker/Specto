import CryptoKit
import Foundation

// MARK: - GoogleProfile

/// A Google account signed in on this Mac (ADR-0070). Up to five are kept;
/// one is signed in at a time, and the others' sessions wait in their own
/// folders until the user switches to them.
///
/// Holds no cookies and no full email address: only what the account menu
/// shows, and a hash that tells whether a fresh sign-in is an account that is
/// already here.
struct GoogleProfile: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var name: String
    /// Such as "j•••@gmail.com".
    var maskedEmail: String?
    var emailHash: String?
    var thumbnailURL: URL?
    /// The YouTube channel (brand account) the account last used.
    var selectedBrandID: String?
    var addedAt: Date
    var lastUsedAt: Date

    /// A new profile, named once its accounts load.
    init(id: String, now: Date) {
        self.id = id
        self.name = ""
        self.addedAt = now
        self.lastUsedAt = now
    }

    mutating func apply(_ identity: GoogleAccountIdentity, now: Date) {
        self.name = identity.name
        self.maskedEmail = identity.maskedEmail ?? self.maskedEmail
        self.emailHash = identity.emailHash ?? self.emailHash
        self.thumbnailURL = identity.thumbnailURL ?? self.thumbnailURL
        self.lastUsedAt = now
    }

    /// Profile IDs are lowercase UUIDs: they name folders, so nothing else is accepted.
    static func isValidID(_ id: String) -> Bool {
        UUID(uuidString: id) != nil && id == id.lowercased()
    }

    static func makeID() -> String {
        UUID().uuidString.lowercased()
    }
}

// MARK: - GoogleAccountIdentity

/// Who a signed-in session belongs to, from its accounts list.
struct GoogleAccountIdentity: Equatable, Sendable {
    let name: String
    let maskedEmail: String?
    let emailHash: String?
    let thumbnailURL: URL?

    init(name: String, email: String?, thumbnailURL: URL?) {
        self.name = name
        let email = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let usableEmail = email.flatMap { $0.isEmpty ? nil : $0 }
        self.maskedEmail = usableEmail.flatMap(Self.masked)
        self.emailHash = usableEmail.map(Self.hash)
        self.thumbnailURL = thumbnailURL
    }

    /// The Google account itself: its primary identity, not a brand channel.
    init?(response: AccountsListResponse) {
        guard let owner = response.accounts.first(where: \.isPrimary) ?? response.accounts.first else {
            return nil
        }
        self.init(name: owner.name, email: response.googleEmail, thumbnailURL: owner.thumbnailURL)
    }

    static func masked(_ email: String) -> String? {
        guard let at = email.firstIndex(of: "@"), at > email.startIndex else { return nil }
        let domain = email[email.index(after: at)...]
        guard !domain.isEmpty else { return nil }
        return "\(email[email.startIndex])•••@\(domain)"
    }

    static func hash(_ email: String) -> String {
        let digest = SHA256.hash(data: Data("specto.google-profile\u{1F}\(email)".utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - GoogleProfilesSnapshot

/// `Profiles/profiles.json`: the accounts, which one is signed in, and a
/// switch that hasn't finished yet.
struct GoogleProfilesSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1

    /// A switch in progress, so a launch after a crash can finish or undo it.
    struct PendingSwitch: Codable, Equatable, Sendable {
        var fromProfileID: String?
        var toProfileID: String
    }

    var version = Self.currentVersion
    var profiles: [GoogleProfile] = []
    var activeProfileID: String?
    var pendingSwitch: PendingSwitch?

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        self.profiles = try (container.decodeIfPresent([GoogleProfile].self, forKey: .profiles) ?? [])
            .filter { GoogleProfile.isValidID($0.id) }
        self.activeProfileID = try container.decodeIfPresent(String.self, forKey: .activeProfileID)
        self.pendingSwitch = try container.decodeIfPresent(PendingSwitch.self, forKey: .pendingSwitch)
    }

    func profile(id: String) -> GoogleProfile? {
        self.profiles.first { $0.id == id }
    }

    mutating func updateProfile(id: String, _ change: (inout GoogleProfile) -> Void) {
        guard let index = self.profiles.firstIndex(where: { $0.id == id }) else { return }
        change(&self.profiles[index])
    }

    mutating func removeProfile(id: String) {
        self.profiles.removeAll { $0.id == id }
        if self.activeProfileID == id {
            self.activeProfileID = nil
        }
    }

    /// The account used most recently, other than `excludedID`.
    func mostRecentProfile(excluding excludedID: String?) -> GoogleProfile? {
        self.profiles
            .filter { $0.id != excludedID }
            .max { $0.lastUsedAt < $1.lastUsedAt }
    }

    /// The signed-in session turned out to be `identity`, so the active
    /// profile follows it. A fresh session wins over a saved one of the same
    /// account. Returns the profiles whose saved sessions are now stale.
    /// When another saved account turns out to be signed in, the active
    /// profile's session is gone, unless `keepingActiveWithSavedSession`
    /// says it has a saved copy: then it stays listed.
    mutating func signedInAccountDidLoad(
        _ identity: GoogleAccountIdentity,
        now: Date,
        keepingActiveWithSavedSession: Bool = false,
        makeID: () -> String = GoogleProfile.makeID
    ) -> [String] {
        var staleArchives: [String] = []
        let active = self.activeProfileID.flatMap(self.profile(id:))
        let activeID: String
        if let active, active.emailHash == nil || identity.emailHash == nil || active.emailHash == identity.emailHash {
            activeID = active.id
        } else if let hash = identity.emailHash, let saved = self.profiles.first(where: { $0.emailHash == hash }) {
            // Another account here signed in, such as during reauthentication.
            // The session the active profile had is gone.
            if let active, !keepingActiveWithSavedSession {
                self.removeProfile(id: active.id)
                staleArchives.append(active.id)
            }
            activeID = saved.id
            staleArchives.append(saved.id)
        } else {
            if let active {
                self.removeProfile(id: active.id)
                staleArchives.append(active.id)
            }
            activeID = makeID()
            self.profiles.append(GoogleProfile(id: activeID, now: now))
        }
        self.activeProfileID = activeID
        self.updateProfile(id: activeID) { $0.apply(identity, now: now) }
        if let hash = identity.emailHash {
            for duplicate in self.profiles where duplicate.id != activeID && duplicate.emailHash == hash {
                self.removeProfile(id: duplicate.id)
                staleArchives.append(duplicate.id)
            }
        }
        return staleArchives
    }
}

// MARK: - GoogleProfilesLoadResult

enum GoogleProfilesLoadResult: Equatable, Sendable {
    case snapshot(GoogleProfilesSnapshot)
    case notFound
    case failure
}

// MARK: - GoogleProfileStore

/// The registry and the saved sessions of the accounts that aren't signed in,
/// under `Application Support/Specto/Profiles` next to the Guest's library:
/// `profiles.json` and `<profile id>/cookies.dat`, owner-only like the
/// backup file (ADR-0058). The signed-in account's session stays in the
/// backup file itself.
final class GoogleProfileStore: @unchecked Sendable {
    private let directory: URL?
    private let lock = NSLock()
    /// The files of a store that keeps everything in memory.
    private var memoryFiles: [String: Data] = [:]
    private var snapshotSaveFailure: (@Sendable (GoogleProfilesSnapshot) -> Bool)?

    /// Keeps everything in memory. `directory == nil` never touches the disk.
    init(directory: URL?) {
        self.directory = directory
    }

    /// For tests of a store in memory: saving a snapshot this returns true
    /// for fails, as on a full disk.
    var failsSnapshotSave: (@Sendable (GoogleProfilesSnapshot) -> Bool)? {
        get { self.lock.withLock { self.snapshotSaveFailure } }
        set { self.lock.withLock { self.snapshotSaveFailure = newValue } }
    }

    /// The app's store, or an in-memory one under tests.
    static var live: GoogleProfileStore {
        if UITestConfig.isRunningUnitTests || UITestConfig.isUITestMode {
            return GoogleProfileStore(directory: nil)
        }
        // `FavoritesManager.defaultStorageDirectory`, where the Guest's
        // library has its own `Profiles/guest` folder.
        return GoogleProfileStore(directory: URL.applicationSupportDirectory
            .appendingPathComponent("Specto", isDirectory: true)
            .appendingPathComponent("Profiles", isDirectory: true))
    }

    func loadSnapshot() -> GoogleProfilesLoadResult {
        switch self.read("profiles.json") {
        case .failure, nil:
            return .failure
        case let .success(data?):
            guard let snapshot = try? JSONDecoder().decode(GoogleProfilesSnapshot.self, from: data),
                  snapshot.version <= GoogleProfilesSnapshot.currentVersion
            else { return .failure }
            return .snapshot(snapshot)
        case .success(nil):
            return .notFound
        }
    }

    @discardableResult
    func saveSnapshot(_ snapshot: GoogleProfilesSnapshot) -> Bool {
        if self.directory == nil, self.failsSnapshotSave?(snapshot) == true {
            return false
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return false }
        return self.write(data, to: "profiles.json")
    }

    func loadArchive(profileID: String) -> CookieArchiveLoadResult {
        guard GoogleProfile.isValidID(profileID) else { return .notFound }
        switch self.read("\(profileID)/cookies.dat") {
        case let .success(data?): return .data(data)
        case .success(nil): return .notFound
        case .failure, nil: return .failure
        }
    }

    @discardableResult
    func saveArchive(_ data: Data, profileID: String) -> Bool {
        guard GoogleProfile.isValidID(profileID) else { return false }
        return self.write(data, to: "\(profileID)/cookies.dat")
    }

    /// Deletes a profile's folder. Succeeds when there is none.
    @discardableResult
    func deleteArchive(profileID: String) -> Bool {
        guard GoogleProfile.isValidID(profileID) else { return false }
        guard let directory = self.directory else {
            self.lock.withLock { _ = self.memoryFiles.removeValue(forKey: "\(profileID)/cookies.dat") }
            return true
        }
        do {
            try OwnerOnlyFile.remove(at: directory.appendingPathComponent(profileID, isDirectory: true))
            return true
        } catch {
            DiagnosticsLogger.auth.error("Could not delete a saved Google session: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: Files

    private func read(_ relativePath: String) -> Result<Data?, Error>? {
        guard let directory = self.directory else {
            return .success(self.lock.withLock { self.memoryFiles[relativePath] })
        }
        do {
            return try .success(OwnerOnlyFile.read(at: directory.appendingPathComponent(relativePath)))
        } catch {
            DiagnosticsLogger.auth.error("Could not read \(relativePath, privacy: .public): \(error.localizedDescription)")
            return .failure(error)
        }
    }

    private func write(_ data: Data, to relativePath: String) -> Bool {
        guard let directory = self.directory else {
            self.lock.withLock { self.memoryFiles[relativePath] = data }
            return true
        }
        do {
            try OwnerOnlyFile.write(data, to: directory.appendingPathComponent(relativePath))
            return true
        } catch {
            DiagnosticsLogger.auth.error("Could not write \(relativePath, privacy: .public): \(error.localizedDescription)")
            return false
        }
    }
}

// MARK: - Recovery

extension GoogleProfileStore {
    /// The app's store, after `recoverInterruptedSwitch`. Called before
    /// anything reads the backup file.
    static func recoveredAtLaunch() -> GoogleProfileStore {
        let store = Self.live
        store.recoverInterruptedSwitch(liveArchive: .live)
        return store
    }

    /// Finishes or undoes a switch the app quit in the middle of. Runs at
    /// launch, before the launch restore reads the backup file, so the backup
    /// file and the registry agree on who is signed in.
    ///
    /// A switch copies before it deletes: the outgoing session is parked,
    /// then the backup file gets the incoming one, then the incoming
    /// account's folder goes. Whatever step a crash stopped at, every session
    /// is still somewhere.
    func recoverInterruptedSwitch(liveArchive: CookieArchiveStorage, now: Date = Date()) {
        guard case var .snapshot(snapshot) = self.loadSnapshot(),
              let pending = snapshot.pendingSwitch
        else { return }
        let live = liveArchive.loadResult()
        let incoming = self.loadArchive(profileID: pending.toProfileID)
        let parked = pending.fromProfileID.map { self.loadArchive(profileID: $0) } ?? .notFound
        // The saved copy of the session the backup file holds, deleted only
        // once the registry no longer records the switch.
        var redundantArchiveID: String?
        switch (live, incoming, parked) {
        case (.failure, _, _), (_, .failure, _), (_, _, .failure):
            // Try again at the next launch.
            return
        case (.notFound, _, _):
            // Nobody is signed in: the parked session stays switchable.
            snapshot.activeProfileID = nil
        case (_, .notFound, _):
            snapshot.activeProfileID = pending.toProfileID
        case let (.data(liveData), .data(incomingData), parked):
            let parkedData: Data? = if case let .data(data) = parked {
                data
            } else {
                nil
            }
            switch Self.sessionInBackup(live: liveData, incoming: incomingData, parked: parkedData) {
            case .incoming:
                redundantArchiveID = pending.toProfileID
                snapshot.activeProfileID = pending.toProfileID
            case .outgoing:
                redundantArchiveID = pending.fromProfileID
                snapshot.activeProfileID = pending.fromProfileID
            case .unknown:
                // Both stay saved, and the accounts the session loads say
                // whose it is.
                snapshot.activeProfileID = nil
            }
        }
        if let active = snapshot.activeProfileID {
            snapshot.updateProfile(id: active) { $0.lastUsedAt = now }
        }
        snapshot.pendingSwitch = nil
        guard self.saveSnapshot(snapshot) else {
            // The saved accounts stay read-only until a launch settles it.
            DiagnosticsLogger.auth.error("Could not save the end of an account switch interrupted at the last quit")
            return
        }
        if let redundantArchiveID {
            // A copy left behind is harmless: the next park replaces it.
            _ = self.deleteArchive(profileID: redundantArchiveID)
        }
        DiagnosticsLogger.auth.notice("Finished an account switch interrupted at the last quit")
    }

    private enum BackupSession {
        case incoming
        case outgoing
        case unknown
    }

    /// Whose session the backup file holds. Backups made after the switch
    /// refresh its cookies, so when the bytes match neither saved copy, the
    /// primary sign-in cookie, which stays the same for a session, decides.
    private static func sessionInBackup(live: Data, incoming: Data, parked: Data?) -> BackupSession {
        if live == incoming {
            return .incoming
        }
        if let parked, live == parked {
            return .outgoing
        }
        let liveKey = Self.sessionKey(of: live)
        let isIncoming = liveKey != nil && liveKey == Self.sessionKey(of: incoming)
        // Nothing was parked, so the switch stopped before the backup file
        // changed, unless it switched away from no session at all.
        guard let parked else { return isIncoming ? .incoming : .outgoing }
        let isOutgoing = liveKey != nil && liveKey == Self.sessionKey(of: parked)
        switch (isIncoming, isOutgoing) {
        case (true, false): return .incoming
        case (false, true): return .outgoing
        default: return .unknown
        }
    }

    /// The primary sign-in cookie's value in an archive.
    private static func sessionKey(of archive: Data) -> String? {
        let cookies = AuthCookieStorage.decodeCookies(from: archive)
        for name in [WebKitManager.authCookieName, WebKitManager.fallbackAuthCookieName] {
            if let cookie = cookies.first(where: { $0.name == name && $0.domain.hasSuffix("youtube.com") }) {
                return cookie.value
            }
        }
        return nil
    }
}
