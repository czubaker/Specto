import Foundation
import Testing
@testable import Specto

/// Switching, adding and signing out of the Google accounts saved on this Mac
/// (ADR-0070). Sessions here are placeholder strings: the mock's switch makes
/// the incoming archive's text the signed-in SAPISID.
@Suite(.serialized, .tags(.service))
@MainActor
struct GoogleProfileManagerTests {
    private static let idA = "00000000-0000-0000-0000-00000000000a"
    private static let idB = "00000000-0000-0000-0000-00000000000b"
    private static let idC = "00000000-0000-0000-0000-00000000000c"
    private static let brandKey = AccountService.selectedBrandIdDefaultsKey

    @MainActor
    private final class Fixture {
        let webKit: MockWebKitManager
        let store = GoogleProfileStore(directory: nil)
        let client: MockYTMusicClient
        let auth: AuthService
        let account: AccountService
        let defaults: UserDefaults
        private let suiteName: String

        /// `session` is signed in, as Ann.
        init(signedInAs session: String? = "session-a") throws {
            let suiteName = "GoogleProfileManagerTests.\(UUID().uuidString)"
            let webKit = MockWebKitManager()
            let client = MockYTMusicClient()
            let auth = AuthService(webKitManager: webKit)
            self.suiteName = suiteName
            self.defaults = try #require(UserDefaults(suiteName: suiteName))
            self.webKit = webKit
            self.client = client
            self.auth = auth
            self.account = AccountService(ytMusicClient: client, authService: auth, webKitManager: webKit)
            client.accountsListResponse = AccountsListResponse(googleEmail: "ann@example.com", accounts: [
                UserAccount(id: "primary", name: "Ann", handle: nil, brandId: nil, thumbnailURL: nil, isSelected: true),
            ])
            if let session {
                webKit.sapisidValue = session
                webKit.liveSessionArchive = Data(session.utf8)
                auth.completeLogin(sapisid: session)
            }
        }

        func tearDown() {
            self.defaults.removePersistentDomain(forName: self.suiteName)
        }

        /// Saves `profiles`, with a session for each in `sessions`.
        func seed(_ profiles: [GoogleProfile], active: String?, sessions: [String: String] = [:]) {
            var snapshot = GoogleProfilesSnapshot()
            snapshot.profiles = profiles
            snapshot.activeProfileID = active
            self.store.saveSnapshot(snapshot)
            for (id, session) in sessions {
                self.store.saveArchive(Data(session.utf8), profileID: id)
            }
        }

        func makeManager() -> GoogleProfileManager {
            let manager = GoogleProfileManager(
                store: self.store,
                authService: self.auth,
                accountService: self.account,
                webKitManager: self.webKit,
                defaults: self.defaults,
                now: { Date(timeIntervalSince1970: 1_000_000) }
            )
            self.account.signedInAccountDidLoad = { [weak manager] response in
                manager?.signedInAccountDidLoad(response)
            }
            return manager
        }

        func archive(_ id: String) -> CookieArchiveLoadResult {
            self.store.loadArchive(profileID: id)
        }

        /// `profiles.json` as saved, rather than the manager's copy.
        func savedSnapshot() -> GoogleProfilesSnapshot? {
            guard case let .snapshot(snapshot) = self.store.loadSnapshot() else { return nil }
            return snapshot
        }
    }

    /// Starts one sign-out from inside a switch and returns once it began.
    @MainActor
    private final class SignOutStarter {
        private let auth: AuthService
        private var task: Task<Bool, Never>?

        init(_ auth: AuthService) {
            self.auth = auth
        }

        func startOnce() async {
            guard self.task == nil else { return }
            let auth = self.auth
            let sequence = auth.signOutSequence
            var didReturn = false
            self.task = Task {
                let result = await auth.signOut()
                didReturn = true
                return result
            }
            // A sign-out refused before it began returns without advancing
            // the sequence, and the test fails instead of waiting for good.
            while auth.signOutSequence == sequence, !didReturn {
                await Task.yield()
            }
            if auth.signOutSequence == sequence {
                Issue.record("The sign-out returned before it began")
            }
        }

        func result() async -> Bool? {
            await self.task?.value
        }
    }

    private static func accounts(name: String, email: String) -> AccountsListResponse {
        AccountsListResponse(googleEmail: email, accounts: [
            UserAccount(id: "primary", name: name, handle: nil, brandId: nil, thumbnailURL: nil, isSelected: true),
        ])
    }

    /// A backup file in memory holding `session`.
    private static func backupFile(holding session: String) -> CookieArchiveStorage {
        let box = InMemoryCookieArchiveBox()
        box.store(Data(session.utf8))
        return CookieArchiveStorage(
            save: { data, _ in
                box.store(data)
                return true
            },
            loadResult: { box.load().map { .data($0) } ?? .notFound },
            delete: {
                box.store(nil)
                return true
            }
        )
    }

    private static func profile(_ id: String, lastUsed: TimeInterval = 0, brand: String? = nil) -> GoogleProfile {
        var profile = GoogleProfile(id: id, now: Date(timeIntervalSince1970: lastUsed))
        profile.selectedBrandID = brand
        return profile
    }

    private static func session(_ text: String) -> CookieArchiveLoadResult {
        .data(Data(text.utf8))
    }

    // MARK: - Switching

    @Test("Switching parks the signed-in session and signs in to the saved one")
    func switchParksAndInstalls() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed(
            [Self.profile(Self.idA), Self.profile(Self.idB, brand: "brand-b")],
            active: Self.idA,
            sessions: [Self.idB: "session-b"]
        )
        fixture.defaults.set("brand-a", forKey: Self.brandKey)
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB))

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-b"))
        #expect(manager.activeProfileID == Self.idB)
        #expect(manager.snapshot.pendingSwitch == nil)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == .notFound)
        // Each account keeps the channel it was using.
        #expect(manager.snapshot.profile(id: Self.idA)?.selectedBrandID == "brand-a")
        #expect(fixture.defaults.string(forKey: Self.brandKey) == "brand-b")
        #expect(fixture.store.loadSnapshot() == .snapshot(manager.snapshot))

        #expect(await manager.switchToProfile(id: Self.idA))

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        #expect(fixture.archive(Self.idA) == .notFound)
        #expect(fixture.defaults.string(forKey: Self.brandKey) == "brand-a")
    }

    @Test("A status check during a switch doesn't read the half-replaced session")
    func statusCheckDuringSwitchIsIgnored() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()
        let webKit = fixture.webKit
        let auth = fixture.auth
        webKit.switchAuthSessionGate = { @MainActor in
            // The jar's login cookies are gone for a moment mid-switch.
            webKit.sapisidValue = nil
            await auth.checkLoginStatus()
            #expect(auth.state == .loggedIn(sapisid: "session-a"))
        }

        #expect(await manager.switchToProfile(id: Self.idB))

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-b"))
        #expect(manager.profiles.map(\.id).sorted() == [Self.idA, Self.idB].sorted())
        #expect(manager.activeProfileID == Self.idB)
    }

    @Test("A session that didn't take leaves the signed-in account as it was")
    func rolledBackSwitchKeepsTheAccount() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB, brand: "brand-b")], active: Self.idA, sessions: [Self.idB: "session-b"])
        fixture.defaults.set("brand-a", forKey: Self.brandKey)
        fixture.webKit.switchAuthSessionResult = .rolledBack
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
        #expect(manager.activeProfileID == Self.idA)
        #expect(manager.snapshot.pendingSwitch == nil)
        #expect(manager.switchFailureSequence == 1)
        // The parked copy is gone; B's session waits as before.
        #expect(fixture.archive(Self.idA) == .notFound)
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        #expect(fixture.defaults.string(forKey: Self.brandKey) == "brand-a")
    }

    @Test("A saved session that can't be signed in with is removed, and the signed-in account stays")
    func unusableSessionIsRemoved() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed(
            [Self.profile(Self.idA), Self.profile(Self.idB, brand: "brand-b"), Self.profile(Self.idC)],
            active: Self.idA,
            sessions: [Self.idB: "session-b", Self.idC: "session-c"]
        )
        fixture.defaults.set("brand-a", forKey: Self.brandKey)
        fixture.webKit.switchAuthSessionResult = .unusable
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
        #expect(manager.activeProfileID == Self.idA)
        #expect(manager.profiles.map(\.id) == [Self.idA, Self.idC])
        #expect(manager.snapshot.pendingSwitch == nil)
        #expect(fixture.savedSnapshot() == manager.snapshot)
        #expect(manager.switchFailureSequence == 1)
        // Nothing was parked, B's session is gone, and C's waits as before.
        #expect(fixture.archive(Self.idA) == .notFound)
        #expect(fixture.archive(Self.idB) == .notFound)
        #expect(fixture.archive(Self.idC) == Self.session("session-c"))
        #expect(fixture.defaults.string(forKey: Self.brandKey) == "brand-a")
    }

    @Test("When neither session can be put back, both stay saved and nobody is signed in")
    func failedSwitchKeepsBothSessions() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        fixture.webKit.switchAuthSessionResult = .failed
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(fixture.auth.state == .loggedOut)
        #expect(manager.activeProfileID == nil)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))

        fixture.webKit.switchAuthSessionResult = .switched
        #expect(await manager.switchToProfile(id: Self.idA))
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
    }

    @Test("After a failed switch the jar's accounts, not the outgoing account, say who is active")
    func failedSwitchFollowsTheJar() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        var ann = Self.profile(Self.idA)
        ann.emailHash = GoogleAccountIdentity.hash("ann@example.com")
        var bob = Self.profile(Self.idB)
        bob.emailHash = GoogleAccountIdentity.hash("bob@example.com")
        fixture.seed([ann, bob], active: Self.idA, sessions: [Self.idB: "session-b"])
        fixture.webKit.switchAuthSessionResult = .failed
        fixture.webKit.switchAuthSessionFailureLeavesIncoming = true
        // The jar holds Bob's session, so its accounts are Bob's.
        fixture.client.accountsListResponse = Self.accounts(name: "Bob", email: "bob@example.com")
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(manager.switchFailureSequence == 1)
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-b"))
        #expect(manager.profiles.map(\.id).sorted() == [Self.idA, Self.idB].sorted())
        #expect(manager.activeProfileID == Self.idB)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        // The backup file may still hold Ann's session, so Bob's copy stays.
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))

        // Switching back parks the jar's session under Bob, not over Ann's.
        fixture.webKit.switchAuthSessionResult = .switched
        fixture.webKit.switchAuthSessionFailureLeavesIncoming = false
        fixture.client.accountsListResponse = Self.accounts(name: "Ann", email: "ann@example.com")
        #expect(await manager.switchToProfile(id: Self.idA))
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
    }

    @Test("A failed switch from signed out names the session it left in the jar")
    func failedSwitchFromSignedOutNamesTheJar() async throws {
        let fixture = try Fixture(signedInAs: nil)
        defer { fixture.tearDown() }
        var bob = Self.profile(Self.idB)
        bob.emailHash = GoogleAccountIdentity.hash("bob@example.com")
        fixture.seed([bob], active: nil, sessions: [Self.idB: "session-b"])
        fixture.webKit.switchAuthSessionResult = .failed
        fixture.webKit.switchAuthSessionFailureLeavesIncoming = true
        fixture.client.accountsListResponse = Self.accounts(name: "Bob", email: "bob@example.com")
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-b"))
        #expect(manager.activeProfileID == Self.idB)
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
    }

    @Test("A switch refused from signed out stays signed out")
    func refusedSwitchFromSignedOutStaysSignedOut() async throws {
        let fixture = try Fixture(signedInAs: nil)
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idB)], active: nil, sessions: [Self.idB: "session-b"])
        fixture.webKit.switchAuthSessionResult = .unchanged
        fixture.webKit.sapisidValue = "leftover-session"
        let manager = fixture.makeManager()
        let stateBefore = fixture.auth.state

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        // A refusal doesn't turn a leftover cookie into a sign-in.
        #expect(fixture.auth.state == stateBefore)
        #expect(fixture.auth.state.isLoggedIn == false)
        #expect(manager.activeProfileID == nil)
    }

    @Test("An account with a saved copy stays listed when the backup holds another one")
    func activeWithASavedCopyStaysListed() throws {
        // A failed switch kept Bob's copy, and the app quit before a backup
        // held his session, so the next launch restored Ann's.
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        var ann = Self.profile(Self.idA)
        ann.emailHash = GoogleAccountIdentity.hash("ann@example.com")
        var bob = Self.profile(Self.idB)
        bob.emailHash = GoogleAccountIdentity.hash("bob@example.com")
        fixture.seed([ann, bob], active: Self.idB, sessions: [Self.idA: "session-a", Self.idB: "session-b"])
        let manager = fixture.makeManager()

        manager.signedInAccountDidLoad(Self.accounts(name: "Ann", email: "ann@example.com"))

        #expect(manager.activeProfileID == Self.idA)
        #expect(manager.profiles.map(\.id).sorted() == [Self.idA, Self.idB].sorted())
        #expect(fixture.archive(Self.idA) == .notFound)
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
    }

    @Test("With nobody active, accounts without an email don't add a profile")
    func accountsWithoutAnEmailWaitForOne() throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let all = [Self.idA, Self.idB, Self.idC].map { Self.profile($0) }
        fixture.seed(all, active: nil)
        let manager = fixture.makeManager()

        manager.signedInAccountDidLoad(AccountsListResponse(googleEmail: nil, accounts: [
            UserAccount(id: "primary", name: "Ann", handle: nil, brandId: nil, thumbnailURL: nil, isSelected: true),
        ]))

        #expect(manager.profiles.map(\.id) == [Self.idA, Self.idB, Self.idC])
        #expect(manager.activeProfileID == nil)
    }

    @Test("A switch whose end can't be saved keeps every session for the next launch")
    func unrecordedSwitchKeepsBothSessions() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()
        // The switch is recorded, but saving its end fails.
        fixture.store.failsSnapshotSave = { $0.pendingSwitch == nil }

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-b"))
        #expect(manager.switchFailureSequence == 1)
        #expect(manager.isReadOnly == false)
        #expect(manager.activeProfileID == Self.idB)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        let saved = try #require(fixture.savedSnapshot())
        #expect(saved.pendingSwitch == GoogleProfilesSnapshot.PendingSwitch(fromProfileID: Self.idA, toProfileID: Self.idB))

        // A launch now would finish the switch.
        fixture.store.failsSnapshotSave = nil
        fixture.store.recoverInterruptedSwitch(liveArchive: Self.backupFile(holding: "session-b"))
        let recovered = try #require(fixture.savedSnapshot())
        #expect(recovered.activeProfileID == Self.idB)
        #expect(recovered.pendingSwitch == nil)
        #expect(fixture.archive(Self.idB) == .notFound)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
    }

    @Test("After a switch whose end wasn't saved, the next switch parks the session under its own account")
    func switchAfterAnUnrecordedEndParksTheRightSession() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed(
            [Self.profile(Self.idA), Self.profile(Self.idB), Self.profile(Self.idC)],
            active: Self.idA,
            sessions: [Self.idB: "session-b", Self.idC: "session-c"]
        )
        let manager = fixture.makeManager()
        fixture.store.failsSnapshotSave = { $0.pendingSwitch == nil }
        #expect(await manager.switchToProfile(id: Self.idB) == false)
        fixture.store.failsSnapshotSave = nil

        #expect(await manager.switchToProfile(id: Self.idC))

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-c"))
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        #expect(fixture.savedSnapshot()?.activeProfileID == Self.idC)
        #expect(fixture.savedSnapshot()?.pendingSwitch == nil)
    }

    @Test("A switch launch recovery couldn't settle leaves the accounts alone")
    func unsettledSwitchAtLaunchIsReadOnly() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        var snapshot = GoogleProfilesSnapshot()
        snapshot.profiles = [Self.profile(Self.idA), Self.profile(Self.idB)]
        snapshot.activeProfileID = Self.idA
        snapshot.pendingSwitch = .init(fromProfileID: Self.idA, toProfileID: Self.idB)
        fixture.store.saveSnapshot(snapshot)
        fixture.store.saveArchive(Data("session-a".utf8), profileID: Self.idA)
        fixture.store.saveArchive(Data("session-b".utf8), profileID: Self.idB)
        let manager = fixture.makeManager()

        #expect(manager.isReadOnly)
        #expect(await manager.switchToProfile(id: Self.idB) == false)
        #expect(manager.switchFailureSequence == 1)
        #expect(await manager.signOutActiveProfile())

        // Whose session the jar held is unknown, so neither saved one goes.
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
        #expect(fixture.savedSnapshot() == snapshot)
    }

    @Test("A rollback whose end can't be saved keeps the parked session")
    func unrecordedRollbackKeepsTheParkedSession() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        fixture.webKit.switchAuthSessionResult = .rolledBack
        let manager = fixture.makeManager()
        fixture.store.failsSnapshotSave = { $0.pendingSwitch == nil }

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(manager.activeProfileID == Self.idA)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        #expect(fixture.savedSnapshot()?.pendingSwitch != nil)
    }

    @Test("A saved account whose session is gone is removed")
    func missingSessionDropsTheProfile() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA)
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(manager.profiles.map(\.id) == [Self.idA])
        #expect(manager.switchFailureSequence == 1)
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
    }

    @Test("A session from before saved accounts is kept when switching away")
    func unsavedSessionIsParked() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idB)], active: nil, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB))

        let parked = try #require(manager.profiles.first { $0.id != Self.idB })
        #expect(fixture.archive(parked.id) == Self.session("session-a"))
        #expect(manager.activeProfileID == Self.idB)
    }

    @Test("A signed-in session that can't be listed isn't switched or added away from")
    func unlistableSessionStopsTheSwitch() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idB)], active: nil, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()
        // Listing the signed-in session fails; everything else saves.
        fixture.store.failsSnapshotSave = { $0.pendingSwitch == nil && $0.activeProfileID != nil }

        #expect(await manager.switchToProfile(id: Self.idB) == false)
        #expect(await manager.addProfile(archive: Data("session-c".utf8)) == false)

        #expect(manager.switchFailureSequence == 2)
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
        #expect(manager.profiles.map(\.id) == [Self.idB])
    }

    @Test("A switch to a session with the same SAPISID loads its accounts")
    func sameSAPISIDSwitchLoadsAccounts() async throws {
        let fixture = try Fixture(signedInAs: "shared-session")
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "shared-session"])
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB))

        #expect(fixture.auth.state == .loggedIn(sapisid: "shared-session"))
        #expect(fixture.account.accounts.map(\.name) == ["Ann"])
        #expect(manager.activeProfileID == Self.idB)
    }

    // MARK: - Signing Out During a Switch

    @Test("A sign-out that begins before the sessions change stops the switch")
    func signOutBeforeTheSwapStopsTheSwitch() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()
        let signOut = SignOutStarter(fixture.auth)
        fixture.auth.setSignOutPreparation { await signOut.startOnce() }

        #expect(await manager.switchToProfile(id: Self.idB) == false)
        #expect(await signOut.result() == true)

        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
        #expect(fixture.auth.state == .loggedOut)
        #expect(fixture.webKit.sapisidValue == nil)
        // Ann was signed in, so she goes; Bob's session waits as before.
        #expect(manager.profiles.map(\.id) == [Self.idB])
        #expect(manager.activeProfileID == nil)
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        #expect(manager.switchFailureSequence == 0)
    }

    @Test("A sign-out that begins mid-switch clears the cookies after the switch ends")
    func signOutDuringTheSwapClearsAfterIt() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()
        let webKit = fixture.webKit
        let signOut = SignOutStarter(fixture.auth)
        webKit.switchAuthSessionGate = { @MainActor in
            await signOut.startOnce()
            // The sign-out gets every chance to reach the cookies first.
            for _ in 0 ..< 50 {
                await Task.yield()
            }
            #expect(webKit.clearAllDataCalled == false)
        }

        #expect(await manager.switchToProfile(id: Self.idB) == false)
        #expect(await signOut.result() == true)

        #expect(webKit.sapisidValue == nil)
        #expect(webKit.liveSessionArchive == nil)
        #expect(fixture.auth.state == .loggedOut)
        // Bob was signed in when the switch ended, so he goes; Ann's parked session stays.
        #expect(manager.profiles.map(\.id) == [Self.idA])
        #expect(manager.activeProfileID == nil)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == .notFound)
    }

    @Test("A sign-out during a switch whose end can't be saved still removes the cleared account")
    func signOutDuringAnUnsavedSwitchEnd() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()
        let signOut = SignOutStarter(fixture.auth)
        fixture.webKit.switchAuthSessionGate = { @MainActor in
            await signOut.startOnce()
        }
        // Only the end of the switch, with Bob signed in, fails to save.
        let idB = Self.idB
        fixture.store.failsSnapshotSave = { $0.pendingSwitch == nil && $0.activeProfileID == idB }

        #expect(await manager.switchToProfile(id: Self.idB) == false)
        #expect(await signOut.result() == true)

        #expect(fixture.auth.state == .loggedOut)
        #expect(manager.profiles.map(\.id) == [Self.idA])
        #expect(manager.activeProfileID == nil)
        #expect(fixture.savedSnapshot() == manager.snapshot)
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(Self.idB) == .notFound)
    }

    @Test("A sign-out refused before it begins keeps the account")
    func refusedSignOutKeepsTheAccount() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        fixture.webKit.invalidateAuthCookieRestorationResult = false
        let manager = fixture.makeManager()

        #expect(await manager.signOutActiveProfile() == false)

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
        #expect(manager.profiles.map(\.id) == [Self.idA, Self.idB])
        #expect(manager.activeProfileID == Self.idA)
    }

    // MARK: - Adding

    @Test("An added account that is signed in stays listed when the end of its switch can't be saved")
    func addedAccountWithAnUnsavedEndStays() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA)], active: Self.idA)
        let manager = fixture.makeManager()
        // The end of the switch, with the new account active, fails to save.
        let idA = Self.idA
        fixture.store.failsSnapshotSave = { $0.pendingSwitch == nil && $0.activeProfileID != nil && $0.activeProfileID != idA }

        #expect(await manager.addProfile(archive: Data("session-c".utf8)) == false)

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-c"))
        let added = try #require(manager.activeProfileID)
        #expect(added != Self.idA)
        #expect(manager.profiles.map(\.id) == [Self.idA, added])
        // The registry on disk still records the switch, for the next launch.
        #expect(fixture.savedSnapshot()?.pendingSwitch?.toProfileID == added)
        #expect(fixture.archive(added) == Self.session("session-c"))
    }

    @Test("An added account is saved and signed in, and the previous one parked")
    func addProfileSwitchesToIt() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA)], active: Self.idA)
        let manager = fixture.makeManager()

        #expect(await manager.addProfile(archive: Data("session-c".utf8)))

        let added = try #require(manager.activeProfileID)
        #expect(added != Self.idA)
        #expect(manager.profiles.count == 2)
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-c"))
        #expect(fixture.archive(Self.idA) == Self.session("session-a"))
        #expect(fixture.archive(added) == .notFound)
    }

    @Test("An added session that doesn't take is forgotten")
    func failedAddForgetsTheSession() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA)], active: Self.idA)
        fixture.webKit.switchAuthSessionResult = .rolledBack
        let manager = fixture.makeManager()

        #expect(await manager.addProfile(archive: Data("session-c".utf8)) == false)

        #expect(manager.profiles.map(\.id) == [Self.idA])
        #expect(manager.activeProfileID == Self.idA)
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
    }

    @Test("No more than five accounts are kept")
    func addProfileStopsAtTheLimit() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let ids = (1 ... GoogleProfileManager.maximumProfiles).map { _ in GoogleProfile.makeID() }
        fixture.seed(ids.map { Self.profile($0) }, active: ids[0])
        let manager = fixture.makeManager()

        #expect(manager.canAddProfile == false)
        #expect(await manager.addProfile(archive: Data("session-c".utf8)) == false)
        #expect(manager.profiles.count == GoogleProfileManager.maximumProfiles)
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
    }

    @Test("A signed-in session the list doesn't have yet counts toward the five")
    func unsavedSessionCountsTowardTheLimit() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let ids = (1 ..< GoogleProfileManager.maximumProfiles).map { _ in GoogleProfile.makeID() }
        fixture.seed(ids.map { Self.profile($0) }, active: nil)
        let manager = fixture.makeManager()

        #expect(manager.canAddProfile == false)
        #expect(await manager.addProfile(archive: Data("session-c".utf8)) == false)

        #expect(manager.profiles.count == GoogleProfileManager.maximumProfiles - 1)
        #expect(manager.switchFailureSequence == 1)
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
    }

    // MARK: - Signing Out

    @Test("Signing out removes the account and signs in to the one used last")
    func signOutSwitchesToTheMostRecent() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed(
            [Self.profile(Self.idA, lastUsed: 40), Self.profile(Self.idB, lastUsed: 20), Self.profile(Self.idC, lastUsed: 30)],
            active: Self.idA,
            sessions: [Self.idB: "session-b", Self.idC: "session-c"]
        )
        let manager = fixture.makeManager()

        #expect(await manager.signOutActiveProfile())

        #expect(manager.profiles.map(\.id) == [Self.idB, Self.idC])
        #expect(manager.activeProfileID == Self.idC)
        #expect(fixture.auth.state == .loggedIn(sapisid: "session-c"))
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
    }

    @Test("Signing out of the only account leaves nobody signed in")
    func signOutOfTheLastAccount() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA)], active: Self.idA)
        let manager = fixture.makeManager()

        #expect(await manager.signOutActiveProfile())

        #expect(manager.profiles.isEmpty)
        #expect(fixture.auth.state == .loggedOut)
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
    }

    @Test("A sign-out that didn't start here removes the account too")
    func externalSignOutDropsTheProfile() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        let manager = fixture.makeManager()

        #expect(await fixture.auth.signOut())
        manager.authStateDidChange()

        #expect(manager.profiles.map(\.id) == [Self.idB])
        #expect(manager.activeProfileID == nil)
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
    }

    @Test("An expired session keeps its account for signing in again")
    func expiredSessionKeepsTheProfile() throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA)], active: Self.idA)
        let manager = fixture.makeManager()

        fixture.auth.sessionExpired()
        manager.authStateDidChange()

        #expect(manager.profiles.map(\.id) == [Self.idA])
        #expect(manager.activeProfileID == Self.idA)
    }

    @Test("A switch that didn't happen leaves an expired session asking to sign in again")
    func failedSwitchKeepsReauthentication() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB)], active: Self.idA, sessions: [Self.idB: "session-b"])
        fixture.webKit.switchAuthSessionResult = .rolledBack
        let manager = fixture.makeManager()
        fixture.auth.sessionExpired()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(fixture.auth.needsReauth)
        #expect(fixture.auth.state == .loggedOut)
        #expect(manager.activeProfileID == Self.idA)
    }

    // MARK: - Following the Session

    @Test("The signed-in session's accounts name its profile")
    func loadedAccountsNameTheProfile() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        let manager = fixture.makeManager()

        await fixture.account.fetchAccounts()

        let profile = try #require(manager.profiles.first)
        #expect(manager.profiles.count == 1)
        #expect(manager.activeProfileID == profile.id)
        #expect(profile.name == "Ann")
        #expect(profile.maskedEmail == "a•••@example.com")
    }

    @Test("A registry that can't be read is left alone")
    func unreadableRegistryIsReadOnly() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        var newer = GoogleProfilesSnapshot()
        newer.version = GoogleProfilesSnapshot.currentVersion + 1
        newer.profiles = [Self.profile(Self.idB)]
        fixture.store.saveSnapshot(newer)
        fixture.store.saveArchive(Data("session-b".utf8), profileID: Self.idB)
        let manager = fixture.makeManager()

        #expect(manager.isReadOnly)
        #expect(manager.canAddProfile == false)
        #expect(await manager.switchToProfile(id: Self.idB) == false)
        #expect(await manager.addProfile(archive: Data("session-c".utf8)) == false)
        // Both say they couldn't happen.
        #expect(manager.switchFailureSequence == 2)
        await fixture.account.fetchAccounts()

        #expect(fixture.store.loadSnapshot() == .failure)
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
    }
}
