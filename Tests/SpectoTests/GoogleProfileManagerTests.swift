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

    @Test("A failed switch that left the jar alone keeps the signed-in account")
    func failedSwitchWithTheSessionStillSignedIn() async throws {
        let fixture = try Fixture()
        defer { fixture.tearDown() }
        fixture.seed([Self.profile(Self.idA), Self.profile(Self.idB, brand: "brand-b")], active: Self.idA, sessions: [Self.idB: "session-b"])
        fixture.defaults.set("brand-a", forKey: Self.brandKey)
        fixture.webKit.switchAuthSessionResult = .failed
        fixture.webKit.switchAuthSessionFailureKeepsSession = true
        let manager = fixture.makeManager()

        #expect(await manager.switchToProfile(id: Self.idB) == false)

        #expect(fixture.auth.state == .loggedIn(sapisid: "session-a"))
        #expect(manager.activeProfileID == Self.idA)
        #expect(manager.snapshot.pendingSwitch == nil)
        #expect(manager.profiles.count == 2)
        #expect(fixture.defaults.string(forKey: Self.brandKey) == "brand-a")
        #expect(fixture.archive(Self.idB) == Self.session("session-b"))
        #expect(manager.switchFailureSequence == 1)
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

    // MARK: - Adding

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
        await fixture.account.fetchAccounts()

        #expect(fixture.store.loadSnapshot() == .failure)
        #expect(fixture.webKit.switchAuthSessionArchives.isEmpty)
    }
}
