import Foundation
import Observation

/// The Google accounts signed in on this Mac, and switching between them
/// (ADR-0070).
///
/// One account is signed in at a time: its session is the backup file and
/// the live cookie jar, as before. Switching parks that session in the
/// account's folder and installs another one's. Adding an account signs in
/// somewhere else first (`AddGoogleAccountSheet`), so the signed-in account
/// is untouched until the new one has a session.
@MainActor
@Observable
final class GoogleProfileManager {
    static let maximumProfiles = 5

    private(set) var snapshot: GoogleProfilesSnapshot
    /// Whether a switch, an added account or a sign-out is under way.
    private(set) var isBusy = false
    /// Changes when a switch fails, for the window's alert.
    private(set) var switchFailureSequence = 0
    /// `profiles.json` couldn't be read: accounts aren't changed, so a damaged
    /// or newer file is never replaced.
    private(set) var isReadOnly = false

    var profiles: [GoogleProfile] {
        self.snapshot.profiles
    }

    var activeProfileID: String? {
        self.snapshot.activeProfileID
    }

    /// A signed-in session the list doesn't have yet is saved before a new
    /// account is added, so it counts toward the limit too.
    var canAddProfile: Bool {
        let unsavedSessions = self.snapshot.activeProfileID == nil && self.authService.state.isLoggedIn ? 1 : 0
        return !self.isReadOnly && self.profiles.count + unsavedSessions < Self.maximumProfiles
    }

    @ObservationIgnored private let store: GoogleProfileStore
    @ObservationIgnored private let authService: AuthService
    @ObservationIgnored private let accountService: AccountService
    @ObservationIgnored private let webKitManager: any WebKitManagerProtocol
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var handledSignOutSequence: UInt64
    @ObservationIgnored private let logger = DiagnosticsLogger.auth

    init(
        store: GoogleProfileStore,
        authService: AuthService,
        accountService: AccountService,
        webKitManager: any WebKitManagerProtocol,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.authService = authService
        self.accountService = accountService
        self.webKitManager = webKitManager
        self.defaults = defaults
        self.now = now
        self.handledSignOutSequence = authService.signOutSequence
        switch store.loadSnapshot() {
        case let .snapshot(snapshot):
            self.snapshot = snapshot
        case .notFound:
            self.snapshot = GoogleProfilesSnapshot()
        case .failure:
            self.snapshot = GoogleProfilesSnapshot()
            self.isReadOnly = true
            DiagnosticsLogger.auth.error("The saved Google accounts couldn't be read; leaving them as they are")
        }
    }

    // MARK: - Switching

    /// Signs in to a saved account in place of the signed-in one.
    @discardableResult
    func switchToProfile(id: String) async -> Bool {
        guard !self.isBusy else { return false }
        self.isBusy = true
        defer { self.isBusy = false }
        return await self.performSwitch(to: id)
    }

    /// Saves a session signed in through `AddGoogleAccountSheet` as a new
    /// account and switches to it.
    @discardableResult
    func addProfile(archive: Data) async -> Bool {
        guard !self.isBusy else { return false }
        guard self.canAddProfile else {
            // The sheet has closed: say the new sign-in wasn't kept.
            self.reportSwitchFailure()
            return false
        }
        self.isBusy = true
        defer { self.isBusy = false }
        self.registerUnsavedSession()
        let id = GoogleProfile.makeID()
        var next = self.snapshot
        next.profiles.append(GoogleProfile(id: id, now: self.now()))
        guard self.store.saveArchive(archive, profileID: id), self.commit(next) else {
            self.store.deleteArchive(profileID: id)
            self.reportSwitchFailure()
            return false
        }
        if await self.performSwitch(to: id) {
            return true
        }
        // The new session didn't take: forget it.
        var cleanup = self.snapshot
        cleanup.removeProfile(id: id)
        self.commit(cleanup)
        self.store.deleteArchive(profileID: id)
        return false
    }

    /// Signs the signed-in account out of this Mac, then signs in to the
    /// account used most recently, if there is one.
    @discardableResult
    func signOutActiveProfile() async -> Bool {
        guard !self.isBusy else { return false }
        self.isBusy = true
        defer { self.isBusy = false }
        let signedOutID = self.snapshot.activeProfileID
        let didSignOut = await self.authService.signOut()
        self.handledSignOutSequence = self.authService.signOutSequence
        if let signedOutID {
            self.dropProfile(id: signedOutID)
        }
        guard didSignOut else { return false }
        if let next = self.snapshot.mostRecentProfile(excluding: nil) {
            _ = await self.performSwitch(to: next.id)
        }
        return true
    }

    private func performSwitch(to id: String) async -> Bool {
        guard !self.isReadOnly, id != self.snapshot.activeProfileID,
              let target = self.snapshot.profile(id: id)
        else { return false }
        let incoming: Data
        switch self.store.loadArchive(profileID: id) {
        case let .data(data):
            incoming = data
        case .notFound:
            self.logger.error("A saved Google account had no session; removing it")
            self.dropProfile(id: id)
            self.reportSwitchFailure()
            return false
        case .failure:
            self.reportSwitchFailure()
            return false
        }

        self.registerUnsavedSession()
        let fromID = self.snapshot.activeProfileID
        var next = self.snapshot
        if let fromID {
            next.updateProfile(id: fromID) { profile in
                profile.selectedBrandID = self.defaults.string(forKey: AccountService.selectedBrandIdDefaultsKey)
                profile.lastUsedAt = self.now()
            }
        }
        next.pendingSwitch = GoogleProfilesSnapshot.PendingSwitch(fromProfileID: fromID, toProfileID: id)
        guard self.commit(next) else {
            self.reportSwitchFailure()
            return false
        }

        let store = self.store
        var result = AuthSessionSwitchResult.unchanged
        var didRunSwap = false
        _ = await self.authService.switchGoogleSession {
            didRunSwap = true
            self.accountService.clearAccounts()
            self.setSelectedBrandID(target.selectedBrandID)
            result = await self.webKitManager.switchAuthSession(to: incoming) { outgoing in
                // A signed-out jar has nothing worth keeping.
                guard let fromID else { return true }
                return store.saveArchive(outgoing, profileID: fromID)
            }
            return result == .switched
        }

        var finished = self.snapshot
        finished.pendingSwitch = nil
        switch result {
        case .switched:
            store.deleteArchive(profileID: id)
            finished.activeProfileID = id
            finished.updateProfile(id: id) { $0.lastUsedAt = self.now() }
        case .unchanged, .rolledBack:
            // The outgoing session is still the backup file's.
            if let fromID {
                store.deleteArchive(profileID: fromID)
            }
            if didRunSwap {
                self.setSelectedBrandID(fromID.flatMap { finished.profile(id: $0)?.selectedBrandID })
            }
        case .failed:
            // Neither session could be installed, and the outgoing one stays
            // parked. A switch refused before the jar changed leaves it
            // signed in, so it stays the active account.
            if let fromID, await self.webKitManager.getSAPISID() != nil {
                self.setSelectedBrandID(finished.profile(id: fromID)?.selectedBrandID)
            } else {
                finished.activeProfileID = nil
            }
        }
        self.commit(finished)
        guard result == .switched else {
            self.logger.error("Switching Google accounts failed")
            self.reportSwitchFailure()
            if didRunSwap, self.authService.hasPersonalAccount {
                self.accountService.authenticationIdentityDidChange()
                await self.accountService.fetchAccounts()
            }
            return false
        }
        self.logger.notice("Switched Google accounts")
        return true
    }

    // MARK: - Keeping Up With the Session

    /// The signed-in session's accounts loaded: the active profile follows
    /// the account they belong to. A session that predates saved accounts
    /// becomes the first one here.
    func signedInAccountDidLoad(_ response: AccountsListResponse) {
        guard !self.isReadOnly,
              self.authService.state.isLoggedIn,
              self.snapshot.pendingSwitch == nil,
              let identity = GoogleAccountIdentity(response: response)
        else { return }
        var next = self.snapshot
        let staleArchives = next.signedInAccountDidLoad(identity, now: self.now())
        guard next != self.snapshot, self.commit(next) else { return }
        for id in staleArchives {
            self.store.deleteArchive(profileID: id)
        }
    }

    /// Keeps the accounts in step with sign-outs that didn't start here, such
    /// as the sign-in sheet's recovery, and with a session that is gone at
    /// launch: either way, the account it belonged to isn't signed in here
    /// any more.
    func authStateDidChange() {
        guard !self.isBusy, !self.authService.isSwitchingGoogleSession else { return }
        if self.authService.signOutSequence != self.handledSignOutSequence {
            self.handledSignOutSequence = self.authService.signOutSequence
        } else {
            guard self.authService.state == .loggedOut,
                  !self.authService.needsReauth,
                  !self.authService.isCookieRestoreUnavailable,
                  !self.authService.loginCleanupRequired
            else { return }
        }
        if let activeID = self.snapshot.activeProfileID {
            self.dropProfile(id: activeID)
        }
    }

    // MARK: - Helpers

    /// A signed-in session the accounts don't list yet gets a profile, so
    /// switching away parks it instead of dropping it.
    private func registerUnsavedSession() {
        guard self.snapshot.activeProfileID == nil, self.authService.state.isLoggedIn else { return }
        var next = self.snapshot
        var profile = GoogleProfile(id: GoogleProfile.makeID(), now: self.now())
        if let owner = self.accountService.accounts.first(where: \.isPrimary) {
            profile.name = owner.name
            profile.thumbnailURL = owner.thumbnailURL
        }
        next.profiles.append(profile)
        next.activeProfileID = profile.id
        self.commit(next)
    }

    private func dropProfile(id: String) {
        var next = self.snapshot
        next.removeProfile(id: id)
        guard self.commit(next) else { return }
        self.store.deleteArchive(profileID: id)
    }

    private func setSelectedBrandID(_ brandID: String?) {
        if let brandID {
            self.defaults.set(brandID, forKey: AccountService.selectedBrandIdDefaultsKey)
        } else {
            self.defaults.removeObject(forKey: AccountService.selectedBrandIdDefaultsKey)
        }
    }

    private func reportSwitchFailure() {
        self.switchFailureSequence &+= 1
    }

    /// Saves `next` and makes it current. Nothing changes when it can't be saved.
    @discardableResult
    private func commit(_ next: GoogleProfilesSnapshot) -> Bool {
        guard !self.isReadOnly else { return false }
        guard self.store.saveSnapshot(next) else {
            self.logger.error("Could not save the Google accounts")
            return false
        }
        self.snapshot = next
        return true
    }
}
