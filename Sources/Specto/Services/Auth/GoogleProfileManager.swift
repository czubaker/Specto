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
    /// or newer file is never replaced. Also set when it records a switch
    /// launch recovery couldn't settle, until a launch does.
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
    /// A switch failed with the jar and the backup file perhaps holding
    /// different sessions, so the account the jar's accounts name keeps its
    /// saved copy: the backup file may not hold that session yet.
    @ObservationIgnored private var keepsNextActiveSession = false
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
            if snapshot.pendingSwitch != nil {
                // Launch recovery couldn't settle a switch, so who is signed
                // in is unknown until a launch does.
                self.isReadOnly = true
                DiagnosticsLogger.auth.error("An account switch is still unsettled; leaving the saved Google accounts as they are")
            }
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
        guard !self.isReadOnly else {
            // The menu still lists the accounts: say the switch can't happen.
            self.reportSwitchFailure()
            return false
        }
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
        guard self.registerUnsavedSession() else {
            self.reportSwitchFailure()
            return false
        }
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
        // It's signed in, but the end of the switch wasn't saved: the next
        // launch settles it.
        guard self.snapshot.activeProfileID != id else { return false }
        // The new session didn't take: forget it. A switch the list couldn't
        // record keeps its session for the next launch to settle.
        var cleanup = self.snapshot
        cleanup.removeProfile(id: id)
        guard self.commit(cleanup) else { return false }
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
        let signOutSequence = self.authService.signOutSequence
        let didSignOut = await self.authService.signOut()
        self.handledSignOutSequence = self.authService.signOutSequence
        // A sign-out refused before it began leaves the account signed in.
        if let signedOutID, didSignOut || self.authService.signOutSequence != signOutSequence {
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
              let target = self.snapshot.profile(id: id),
              let incoming = self.loadSavedSession(profileID: id)
        else { return false }
        guard self.registerUnsavedSession() else {
            self.reportSwitchFailure()
            return false
        }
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
        let signOutSequence = self.authService.signOutSequence
        let stateBeforeSwitch = self.authService.state
        var result = AuthSessionSwitchResult.unchanged
        var didRunSwap = false
        let didSwitch = await self.authService.switchGoogleSession {
            didRunSwap = true
            self.accountService.clearAccounts()
            self.setSelectedBrandID(target.selectedBrandID)
            result = await self.webKitManager.switchAuthSession(to: incoming) { outgoing in
                // A signed-out jar has nothing worth keeping.
                guard let fromID else { return true }
                return store.saveArchive(outgoing, profileID: fromID)
            }
            return result
        }

        let didRecordEnd = self.recordSwitchEnd(result, from: fromID, to: id, didRunSwap: didRunSwap)
        // Checked even when the end wasn't saved: the sign-out cleared the
        // session either way.
        if self.authService.signOutSequence != signOutSequence {
            // A sign-out began during the switch and clears whichever session
            // it left, so that account goes, as after any other sign-out.
            self.handledSignOutSequence = self.authService.signOutSequence
            if let activeID = self.snapshot.activeProfileID {
                self.dropProfile(id: activeID)
            }
            return false
        }
        guard didRecordEnd else { return false }
        guard didSwitch else {
            self.logger.error("Switching Google accounts failed")
            self.reportSwitchFailure()
            if didRunSwap, self.authService.hasPersonalAccount {
                self.accountService.authenticationIdentityDidChange()
                await self.accountService.fetchAccounts()
            }
            return false
        }
        self.logger.notice("Switched Google accounts")
        if self.authService.state == stateBeforeSwitch, self.authService.hasPersonalAccount {
            // The incoming session has the same SAPISID, so the state didn't
            // change and nothing else reloads the accounts.
            self.accountService.authenticationIdentityDidChange()
            await self.accountService.fetchAccounts()
        }
        return true
    }

    /// A saved account's session, or nil when it can't be switched to.
    private func loadSavedSession(profileID id: String) -> Data? {
        switch self.store.loadArchive(profileID: id) {
        case let .data(data):
            return data
        case .notFound:
            self.logger.error("A saved Google account had no session; removing it")
            self.dropProfile(id: id)
            self.reportSwitchFailure()
            return nil
        case .failure:
            self.reportSwitchFailure()
            return nil
        }
    }

    /// Saves how a switch ended, then deletes the saved copy it left
    /// redundant. False when that couldn't be saved.
    private func recordSwitchEnd(
        _ result: AuthSessionSwitchResult,
        from fromID: String?,
        to id: String,
        didRunSwap: Bool
    ) -> Bool {
        var finished = self.snapshot
        finished.pendingSwitch = nil
        self.keepsNextActiveSession = result == .failed
        // A saved copy of the session the backup file now holds.
        var redundantArchiveID: String?
        switch result {
        case .switched:
            redundantArchiveID = id
            finished.activeProfileID = id
            finished.updateProfile(id: id) { $0.lastUsedAt = self.now() }
        case .unchanged, .rolledBack, .unusable:
            // The outgoing session is still the backup file's.
            redundantArchiveID = fromID
            if didRunSwap {
                self.setSelectedBrandID(fromID.flatMap { finished.profile(id: $0)?.selectedBrandID })
            }
            if result == .unusable {
                // Its saved session can't be signed in with, so it goes, as
                // one that is missing does, and can be added again.
                self.logger.error("A saved Google account's session can't be used; removing it")
                finished.removeProfile(id: id)
            }
        case .failed:
            // Neither session could be put in place, and the jar may hold
            // either one. Nobody is active until its accounts load, so the
            // next switch can't park it over a saved session. Both stay saved.
            finished.activeProfileID = nil
            self.setSelectedBrandID(nil)
        }
        guard self.commit(finished) else {
            // `profiles.json` still records the switch and every session is
            // still on disk, so the next launch finishes or undoes it, unless
            // a later save records the accounts first. Until then the list
            // here follows who is signed in, so nothing is parked under the
            // wrong account.
            self.logger.error("Could not record the end of a Google account switch; leaving it for the next launch")
            self.snapshot = finished
            self.reportSwitchFailure()
            return false
        }
        if let redundantArchiveID {
            self.store.deleteArchive(profileID: redundantArchiveID)
        }
        if result == .unusable {
            self.store.deleteArchive(profileID: id)
        }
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
        // With nobody active, only the email says which saved account this
        // is; without it, a later response settles it rather than a
        // duplicate, which could also go past the limit.
        guard self.snapshot.activeProfileID != nil || identity.emailHash != nil else { return }
        var next = self.snapshot
        // An active account with a saved copy, such as one a failed switch
        // kept, stays listed when the backup turns out to hold another one.
        let activeHasSavedSession = self.snapshot.activeProfileID.map { id in
            if case .data = self.store.loadArchive(profileID: id) {
                true
            } else {
                false
            }
        } ?? false
        var staleArchives = next.signedInAccountDidLoad(
            identity,
            now: self.now(),
            keepingActiveWithSavedSession: activeHasSavedSession
        )
        if self.keepsNextActiveSession, let activeID = next.activeProfileID {
            staleArchives.removeAll { $0 == activeID }
        }
        guard next != self.snapshot, self.commit(next) else { return }
        self.keepsNextActiveSession = false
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
    /// switching away parks it instead of dropping it. False when it needed
    /// one and the list couldn't be saved.
    private func registerUnsavedSession() -> Bool {
        guard self.snapshot.activeProfileID == nil, self.authService.state.isLoggedIn else { return true }
        var next = self.snapshot
        var profile = GoogleProfile(id: GoogleProfile.makeID(), now: self.now())
        if let owner = self.accountService.accounts.first(where: \.isPrimary) {
            profile.name = owner.name
            profile.thumbnailURL = owner.thumbnailURL
        }
        next.profiles.append(profile)
        next.activeProfileID = profile.id
        return self.commit(next)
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
