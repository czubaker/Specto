import Foundation
import Testing
@testable import Specto

/// The saved Google accounts' registry, their files, and finishing a switch
/// the app quit in the middle of (ADR-0070).
@Suite(.tags(.service))
struct GoogleProfilesTests {
    private static let now = Date(timeIntervalSince1970: 1_000_000)
    private static let idA = "00000000-0000-0000-0000-00000000000a"
    private static let idB = "00000000-0000-0000-0000-00000000000b"
    private static let idC = "00000000-0000-0000-0000-00000000000c"

    private static func identity(_ name: String, email: String?) -> GoogleAccountIdentity {
        GoogleAccountIdentity(name: name, email: email, thumbnailURL: nil)
    }

    private static func profile(_ id: String, email: String?, lastUsed: TimeInterval = 0) -> GoogleProfile {
        var profile = GoogleProfile(id: id, now: Date(timeIntervalSince1970: lastUsed))
        profile.name = id
        profile.emailHash = email.map(GoogleAccountIdentity.hash)
        return profile
    }

    // MARK: - Identity

    @Test("An email is kept only masked and hashed, whatever its case")
    func identityMasksAndHashes() {
        let identity = Self.identity("Jo", email: " Jo.Smith@Example.com ")
        #expect(identity.maskedEmail == "j•••@example.com")
        #expect(identity.emailHash == GoogleAccountIdentity.hash("jo.smith@example.com"))
        #expect(identity.emailHash?.contains("example") == false)
        #expect(Self.identity("Jo", email: "").emailHash == nil)
        #expect(GoogleAccountIdentity.masked("no-at-sign") == nil)
    }

    @Test("The account's own name, not a brand channel's, names the profile")
    func identityUsesThePrimaryAccount() throws {
        let response = AccountsListResponse(googleEmail: "user@example.com", accounts: [
            UserAccount(id: "brand", name: "Channel", handle: nil, brandId: "b1", thumbnailURL: nil, isSelected: true),
            UserAccount(id: "primary", name: "Owner", handle: nil, brandId: nil, thumbnailURL: nil, isSelected: false),
        ])
        let identity = try #require(GoogleAccountIdentity(response: response))
        #expect(identity.name == "Owner")
        #expect(GoogleAccountIdentity(response: AccountsListResponse(googleEmail: nil, accounts: [])) == nil)
    }

    // MARK: - Following the Signed-In Session

    @Test("A session from before saved accounts becomes the first one")
    func firstSessionBecomesAProfile() {
        var snapshot = GoogleProfilesSnapshot()
        let stale = snapshot.signedInAccountDidLoad(Self.identity("Ann", email: "ann@example.com"), now: Self.now) { Self.idA }

        #expect(stale.isEmpty)
        #expect(snapshot.activeProfileID == Self.idA)
        #expect(snapshot.profiles.map(\.name) == ["Ann"])
        #expect(snapshot.profiles.first?.maskedEmail == "a•••@example.com")
    }

    @Test("The same account refreshes its profile; a saved copy of it is stale")
    func sameAccountRefreshes() {
        var snapshot = GoogleProfilesSnapshot()
        snapshot.profiles = [Self.profile(Self.idA, email: "ann@example.com"), Self.profile(Self.idB, email: "ann@example.com")]
        snapshot.activeProfileID = Self.idA

        let stale = snapshot.signedInAccountDidLoad(Self.identity("Ann New", email: "ann@example.com"), now: Self.now)

        #expect(stale == [Self.idB])
        #expect(snapshot.profiles.map(\.id) == [Self.idA])
        #expect(snapshot.profiles.first?.name == "Ann New")
        #expect(snapshot.profiles.first?.lastUsedAt == Self.now)
    }

    @Test("A profile added a moment ago takes the identity of its session")
    func newProfileTakesItsIdentity() {
        var snapshot = GoogleProfilesSnapshot()
        snapshot.profiles = [Self.profile(Self.idA, email: "ann@example.com"), Self.profile(Self.idB, email: nil)]
        snapshot.activeProfileID = Self.idB

        let stale = snapshot.signedInAccountDidLoad(Self.identity("Ann", email: "ann@example.com"), now: Self.now)

        // Ann was already here: the fresh session wins over her saved one.
        #expect(stale == [Self.idA])
        #expect(snapshot.profiles.map(\.id) == [Self.idB])
        #expect(snapshot.activeProfileID == Self.idB)
    }

    @Test("Signing in again as another saved account makes that one active")
    func anotherSavedAccountSignsIn() {
        var snapshot = GoogleProfilesSnapshot()
        snapshot.profiles = [Self.profile(Self.idA, email: "ann@example.com"), Self.profile(Self.idB, email: "bob@example.com")]
        snapshot.activeProfileID = Self.idA

        let stale = snapshot.signedInAccountDidLoad(Self.identity("Bob", email: "bob@example.com"), now: Self.now)

        // Ann's session was replaced; Bob's saved one is older than this.
        #expect(Set(stale) == [Self.idA, Self.idB])
        #expect(snapshot.profiles.map(\.id) == [Self.idB])
        #expect(snapshot.activeProfileID == Self.idB)
    }

    @Test("A new account in place of the active one gets its own profile")
    func newAccountReplacesTheActiveOne() {
        var snapshot = GoogleProfilesSnapshot()
        snapshot.profiles = [Self.profile(Self.idA, email: "ann@example.com"), Self.profile(Self.idB, email: "bob@example.com")]
        snapshot.activeProfileID = Self.idA

        let stale = snapshot.signedInAccountDidLoad(Self.identity("Cy", email: "cy@example.com"), now: Self.now) { Self.idC }

        #expect(stale == [Self.idA])
        #expect(snapshot.profiles.map(\.id) == [Self.idB, Self.idC])
        #expect(snapshot.activeProfileID == Self.idC)
    }

    @Test("The account used most recently comes next")
    func mostRecentProfile() {
        var snapshot = GoogleProfilesSnapshot()
        snapshot.profiles = [
            Self.profile(Self.idA, email: nil, lastUsed: 30),
            Self.profile(Self.idB, email: nil, lastUsed: 20),
            Self.profile(Self.idC, email: nil, lastUsed: 10),
        ]
        #expect(snapshot.mostRecentProfile(excluding: Self.idA)?.id == Self.idB)
        #expect(snapshot.mostRecentProfile(excluding: nil)?.id == Self.idA)
    }

    // MARK: - Files

    @Test("The registry and saved sessions are owner-only files in their own folders")
    func storeWritesOwnerOnlyFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GoogleProfilesTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GoogleProfileStore(directory: directory)
        var snapshot = GoogleProfilesSnapshot()
        snapshot.profiles = [Self.profile(Self.idA, email: "ann@example.com")]
        snapshot.activeProfileID = Self.idA

        #expect(store.loadSnapshot() == .notFound)
        #expect(store.saveSnapshot(snapshot))
        #expect(store.saveArchive(Data("session-b".utf8), profileID: Self.idB))
        #expect(store.loadSnapshot() == .snapshot(snapshot))
        #expect(store.loadArchive(profileID: Self.idB) == .data(Data("session-b".utf8)))

        for path in ["profiles.json", "\(Self.idB)/cookies.dat"] {
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(path).path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }

        #expect(store.deleteArchive(profileID: Self.idB))
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(Self.idB).path))
        #expect(store.loadArchive(profileID: Self.idB) == .notFound)
    }

    @Test("Only profile IDs name folders, and a newer registry is left alone")
    func storeRefusesOtherNames() throws {
        let store = GoogleProfileStore(directory: nil)
        #expect(!store.saveArchive(Data("x".utf8), profileID: "guest"))
        #expect(!store.saveArchive(Data("x".utf8), profileID: "../cookies"))
        #expect(!store.deleteArchive(profileID: "guest"))

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GoogleProfilesTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try OwnerOnlyFile.write(Data(#"{"version": 99, "profiles": []}"#.utf8), to: directory.appendingPathComponent("profiles.json"))
        #expect(GoogleProfileStore(directory: directory).loadSnapshot() == .failure)
    }

    // MARK: - Recovery

    private struct RecoveryFixture {
        let store = GoogleProfileStore(directory: nil)
        let live = InMemoryCookieArchiveBox()
        var liveStorage: CookieArchiveStorage {
            let live = self.live
            return CookieArchiveStorage(
                save: { data, _ in
                    live.store(data)
                    return true
                },
                loadResult: { live.load().map { .data($0) } ?? .notFound },
                delete: {
                    live.store(nil)
                    return true
                }
            )
        }

        init(liveArchive: String?) {
            var snapshot = GoogleProfilesSnapshot()
            let idA = GoogleProfilesTests.idA
            let idB = GoogleProfilesTests.idB
            let now = GoogleProfilesTests.now
            snapshot.profiles = [GoogleProfile(id: idA, now: now), GoogleProfile(id: idB, now: now)]
            snapshot.activeProfileID = idA
            snapshot.pendingSwitch = .init(fromProfileID: idA, toProfileID: idB)
            self.store.saveSnapshot(snapshot)
            self.live.store(liveArchive.map { Data($0.utf8) })
        }

        var snapshot: GoogleProfilesSnapshot? {
            guard case let .snapshot(snapshot) = self.store.loadSnapshot() else { return nil }
            return snapshot
        }
    }

    @Test("A quit after the backup file changed hands finishes the switch")
    func recoveryCompletesAfterTheSwap() {
        let fixture = RecoveryFixture(liveArchive: "session-b")
        fixture.store.saveArchive(Data("session-a".utf8), profileID: Self.idA)
        fixture.store.saveArchive(Data("session-b".utf8), profileID: Self.idB)

        fixture.store.recoverInterruptedSwitch(liveArchive: fixture.liveStorage, now: Self.now)

        #expect(fixture.snapshot?.activeProfileID == Self.idB)
        #expect(fixture.snapshot?.pendingSwitch == nil)
        #expect(fixture.store.loadArchive(profileID: Self.idB) == .notFound)
        #expect(fixture.store.loadArchive(profileID: Self.idA) == .data(Data("session-a".utf8)))
    }

    @Test("A quit before the backup file changed hands undoes the switch")
    func recoveryRollsBackBeforeTheSwap() {
        let fixture = RecoveryFixture(liveArchive: "session-a")
        fixture.store.saveArchive(Data("session-a".utf8), profileID: Self.idA)
        fixture.store.saveArchive(Data("session-b".utf8), profileID: Self.idB)

        fixture.store.recoverInterruptedSwitch(liveArchive: fixture.liveStorage, now: Self.now)

        #expect(fixture.snapshot?.activeProfileID == Self.idA)
        #expect(fixture.snapshot?.pendingSwitch == nil)
        // The parked copy is gone; B's session waits as before.
        #expect(fixture.store.loadArchive(profileID: Self.idA) == .notFound)
        #expect(fixture.store.loadArchive(profileID: Self.idB) == .data(Data("session-b".utf8)))
        #expect(fixture.live.load() == Data("session-a".utf8))
    }

    @Test("A quit after B's folder went finishes the switch")
    func recoveryCompletesAfterTheCleanup() {
        let fixture = RecoveryFixture(liveArchive: "session-b")
        fixture.store.saveArchive(Data("session-a".utf8), profileID: Self.idA)

        fixture.store.recoverInterruptedSwitch(liveArchive: fixture.liveStorage, now: Self.now)

        #expect(fixture.snapshot?.activeProfileID == Self.idB)
        #expect(fixture.snapshot?.pendingSwitch == nil)
    }

    @Test("With no backup file, nobody is signed in, even when B's folder went")
    func recoveryWithoutABackupSignsNobodyIn() {
        let fixture = RecoveryFixture(liveArchive: nil)
        fixture.store.saveArchive(Data("session-a".utf8), profileID: Self.idA)

        fixture.store.recoverInterruptedSwitch(liveArchive: fixture.liveStorage, now: Self.now)

        #expect(fixture.snapshot?.activeProfileID == nil)
        #expect(fixture.snapshot?.pendingSwitch == nil)
        #expect(fixture.store.loadArchive(profileID: Self.idA) == .data(Data("session-a".utf8)))
    }

    @Test("A recovery that can't be saved keeps every saved copy")
    func unsavedRecoveryKeepsBothCopies() {
        for live in ["session-a", "session-b"] {
            let fixture = RecoveryFixture(liveArchive: live)
            fixture.store.saveArchive(Data("session-a".utf8), profileID: Self.idA)
            fixture.store.saveArchive(Data("session-b".utf8), profileID: Self.idB)
            fixture.store.failsSnapshotSave = { _ in true }

            fixture.store.recoverInterruptedSwitch(liveArchive: fixture.liveStorage, now: Self.now)

            #expect(fixture.snapshot?.pendingSwitch != nil)
            #expect(fixture.store.loadArchive(profileID: Self.idA) == .data(Data("session-a".utf8)))
            #expect(fixture.store.loadArchive(profileID: Self.idB) == .data(Data("session-b".utf8)))
        }
    }

    @Test("A backup file refreshed since the swap still finishes the switch")
    func recoveryFollowsARefreshedSession() throws {
        let fixture = RecoveryFixture(liveArchive: nil)
        let sessionA = try Self.archive(sapisid: "mock-session-a", sid: "mock-sid-a")
        fixture.store.saveArchive(sessionA, profileID: Self.idA)
        try fixture.store.saveArchive(Self.archive(sapisid: "mock-session-b", sid: "mock-sid-b"), profileID: Self.idB)
        // Backups since the swap refreshed B's cookies around the same session.
        try fixture.live.store(Self.archive(sapisid: "mock-session-b", sid: "mock-sid-b-refreshed"))

        fixture.store.recoverInterruptedSwitch(liveArchive: fixture.liveStorage, now: Self.now)

        #expect(fixture.snapshot?.activeProfileID == Self.idB)
        #expect(fixture.store.loadArchive(profileID: Self.idB) == .notFound)
        #expect(fixture.store.loadArchive(profileID: Self.idA) == .data(sessionA))
    }

    @Test("A backup file that matches neither session keeps both")
    func recoveryKeepsBothWhenItCantTell() {
        let fixture = RecoveryFixture(liveArchive: "session-c")
        fixture.store.saveArchive(Data("session-a".utf8), profileID: Self.idA)
        fixture.store.saveArchive(Data("session-b".utf8), profileID: Self.idB)

        fixture.store.recoverInterruptedSwitch(liveArchive: fixture.liveStorage, now: Self.now)

        #expect(fixture.snapshot?.activeProfileID == nil)
        #expect(fixture.snapshot?.pendingSwitch == nil)
        #expect(fixture.store.loadArchive(profileID: Self.idA) == .data(Data("session-a".utf8)))
        #expect(fixture.store.loadArchive(profileID: Self.idB) == .data(Data("session-b".utf8)))
    }

    private static func archive(sapisid: String, sid: String) throws -> Data {
        let cookies = try [("SAPISID", sapisid), ("SID", sid)].map { name, value in
            try #require(HTTPCookie(properties: [
                .name: name,
                .value: value,
                .domain: ".youtube.com",
                .path: "/",
                .expires: Date().addingTimeInterval(3600),
            ]))
        }
        guard case let .archive(data, _) = AuthCookieStorage.makeArchiveResult(from: cookies) else {
            Issue.record("Could not archive the test cookies")
            throw CancellationError()
        }
        return data
    }

    @Test("An unreadable backup file leaves the switch for the next launch")
    func recoveryWaitsForReadableFiles() {
        let fixture = RecoveryFixture(liveArchive: "session-a")
        let failing = CookieArchiveStorage(save: { _, _ in false }, loadResult: { .failure }, delete: { false })

        fixture.store.recoverInterruptedSwitch(liveArchive: failing, now: Self.now)

        #expect(fixture.snapshot?.pendingSwitch == .init(fromProfileID: Self.idA, toProfileID: Self.idB))
    }
}
