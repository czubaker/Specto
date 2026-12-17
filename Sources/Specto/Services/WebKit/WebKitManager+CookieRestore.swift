import Foundation
import WebKit

// MARK: - CookieRestoreResult

enum CookieRestoreResult: Equatable, Sendable {
    case ready
    case unavailable
    case failed
}

// MARK: - Startup Cookie Restoration

extension WebKitManager {
    var canPersistAuthCookies: Bool {
        self.initialCookieRestoreResult == .ready
            && !self.isRestoringCookies
            && !self.isClearingAuthCookies
            && !self.isSwitchingAuthSessions
    }

    func startInitialCookieRestore() {
        guard self.initialCookieRestoreTask == nil,
              !self.isClearingAuthCookies,
              !self.authCookieClearCoordinator.isBusy
        else { return }

        self.initialCookieRestoreResult = .unavailable
        let pendingBackup = self.cookieDebounceTask
        let forcedBackup = self.forcedCookieBackupTask
        pendingBackup?.cancel()
        forcedBackup?.cancel()
        self.cookieDebounceTask = nil
        let restoreGeneration = self.authCookieOperationFence.generation
        self.initialCookieRestoreTask = Task { @MainActor in
            await pendingBackup?.value
            _ = await forcedBackup?.value
            let result = await self.restoreAuthCookiesFromBackup(
                expectedGeneration: restoreGeneration
            )
            self.initialCookieRestoreResult = result
            self.initialCookieRestoreTask = nil
            return result
        }
    }

    /// Joins the current restore, or retries a previous non-destructive storage failure.
    func waitForInitialCookieRestore() async -> CookieRestoreResult {
        if self.initialCookieRestoreTask == nil, self.initialCookieRestoreResult == .unavailable {
            self.startInitialCookieRestore()
        }
        if let restoreTask = self.initialCookieRestoreTask {
            return await restoreTask.value
        }
        return self.initialCookieRestoreResult
    }

    /// Restores auth cookies from the configured archive storage to WebKit.
    /// Release builds first move a backup that Specto 1.0.0 or 1.0.1 left in the
    /// Keychain into the backup files, once.
    func restoreAuthCookiesFromBackup(expectedGeneration: UInt64) async -> CookieRestoreResult {
        self.isRestoringCookies = true
        defer { self.isRestoringCookies = false }

        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .failed }

        // Wait a moment for WebKit to fully initialize
        try? await Task.sleep(for: .milliseconds(100))
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .failed }

        #if !DEBUG
            // Before the restore policy is read: the migration brings it along.
            // A Keychain read can wait on a password prompt, so it runs detached
            // from the main actor.
            await Task.detached(priority: .utility) {
                LegacyKeychainCookieMigration.runIfNeeded()
            }.value
            guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .failed }
        #endif

        switch await self.cookieArchiveQueue.restoreDecision() {
        case .allowed:
            break
        case .denied:
            self.logger.notice("Cookie restoration is denied after an earlier invalidation; clearing the saved archive and live login cookies")
            let didDeletePersistedCookies = await self.cookieArchiveQueue.invalidateAndDelete()
            guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .failed }
            let didClearLiveCookies = await self.clearLiveLoginSessionCookies(
                expectedGeneration: expectedGeneration
            )
            return didDeletePersistedCookies && didClearLiveCookies ? .ready : .failed
        case .unavailable:
            self.logger.error("Cookie restore policy could not be read; preserving live cookies and the archive for retry")
            return .unavailable
        }

        let existingCookies = await self.dataStore.httpCookieStore.allCookies()
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .failed }
        self.logger.info("WebKit has \(existingCookies.count) cookies on startup")

        // Archive I/O runs on the injected storage queue, never on the main actor.
        let archiveResult = await self.cookieArchiveQueue.loadArchiveResult()
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .failed }

        switch archiveResult {
        case .failure:
            self.logger.error("Cookie backup storage could not be read; preserving live cookies and the archive for retry")
            return .unavailable
        case .notFound:
            // Explicit invalidation persists a denied restore policy before it
            // deletes the archive. An allowed policy with no archive is not an
            // authoritative sign-out signal and may coexist with a live login.
            self.logger.info("No cookies found in archive storage; preserving the live WebKit session")
            return .ready
        case let .data(archiveData):
            // WebKit's own jar wins when it holds the archive's session, kept up to date
            // (ADR-0037, addendum).
            if await self.keepsLiveSession(existingCookies, over: archiveData, expectedGeneration: expectedGeneration) {
                return .ready
            }
            guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .failed }
            // Otherwise the persisted archive is the source of truth for login-session
            // state. Preserve unrelated Google/YouTube preference cookies.
            guard await self.clearLiveLoginSessionCookies(
                expectedGeneration: expectedGeneration
            ) else { return .failed }
            let didRestore = await self.restoreArchivedAuthCookies(
                archiveData,
                expectedGeneration: expectedGeneration
            )
            return didRestore ? .ready : .failed
        }
    }

    /// Keeps WebKit's login cookies, and writes them to the archive, when `StartupCookieChoice`
    /// says they are the archive's session, kept up to date. One line in the log either way,
    /// without a cookie's name, value or length.
    private func keepsLiveSession(
        _ liveCookies: [HTTPCookie],
        over archiveData: Data,
        expectedGeneration: UInt64
    ) async -> Bool {
        let choice = StartupCookieChoice.make(
            live: liveCookies,
            archived: AuthCookieStorage.decodeCookies(from: archiveData)
        )
        guard choice == .keepLive,
              case let .archive(data, cookieCount) = AuthCookieStorage.makeArchiveResult(from: liveCookies)
        else {
            // Literal lines only: a runtime string would be redacted in the log.
            if choice == .restoreArchive(sameSession: false) {
                self.logger.notice("Startup cookies: archive restored (not the same session)")
            } else {
                self.logger.notice("Startup cookies: archive restored (same session, live jar not complete or not newer)")
            }
            return false
        }
        let generation = await self.cookieArchiveQueue.reserveGeneration()
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return false }
        let saved = await self.cookieArchiveQueue.save(
            archiveData: data,
            cookieCount: cookieCount,
            generation: generation
        )
        if saved.isPersisted {
            self.logger.notice("Startup cookies: live jar kept (same session as the archive, archive rewritten)")
        } else {
            self.logger.notice("Startup cookies: live jar kept (same session as the archive, archive not rewritten)")
        }
        return true
    }

    private func restoreArchivedAuthCookies(
        _ archiveData: Data,
        expectedGeneration: UInt64
    ) async -> Bool {
        switch await self.installArchivedAuthCookies(archiveData, expectedGeneration: expectedGeneration) {
        case .installed:
            return true
        case .interrupted:
            return false
        case .invalid:
            _ = await self.quarantineFailedAuthCookieRestore(
                expectedGeneration: expectedGeneration
            )
            return false
        }
    }

    enum ArchivedAuthCookieInstallResult {
        case installed
        /// A sign-out or cancellation stopped it part way.
        case interrupted
        /// The archive holds no usable session, or WebKit didn't keep it.
        case invalid
    }

    /// Sets an archive's auth cookies in the live jar and checks that they
    /// took. The caller clears the live login cookies first.
    func installArchivedAuthCookies(
        _ archiveData: Data,
        expectedGeneration: UInt64
    ) async -> ArchivedAuthCookieInstallResult {
        let archivedCookies = AuthCookieStorage.decodeCookies(from: archiveData)
        guard !archivedCookies.isEmpty else {
            self.logger.error("Cookie archive contained no restorable authentication cookies")
            return .invalid
        }
        let expectedState = CookieArchiveVerificationState.make(from: archivedCookies)
        guard case .snapshot = expectedState else {
            self.logger.error("Cookie archive could not produce a verifiable authentication snapshot")
            return .invalid
        }
        let expectedPrimarySession = archivedCookies.contains { cookie in
            AuthCookieStorage.isValidAuthCookie(cookie)
                && (cookie.name == "SAPISID" || cookie.name == "__Secure-3PAPISID")
        }
        guard expectedPrimarySession else {
            self.logger.error("Cookie archive does not contain a primary authentication cookie")
            return .invalid
        }

        self.logger.notice("Replacing live login cookies with \(archivedCookies.count) archived auth cookies")
        for cookie in archivedCookies {
            guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .interrupted }
            await self.dataStore.httpCookieStore.setCookie(cookie)
        }
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .interrupted }

        let cookies = await self.dataStore.httpCookieStore.allCookies()
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return .interrupted }
        let restoredState = CookieArchiveVerificationState.make(from: cookies)
        guard restoredState.matches(expectedState) else {
            self.logger.error("✗ Failed to restore auth cookies - the cookie backup may be corrupted")
            return .invalid
        }
        self.logger.info("✓ Auth cookies restored from the cookie backup (\(cookies.count) total cookies)")
        return .installed
    }

    func quarantineFailedAuthCookieRestore(expectedGeneration: UInt64) async -> Bool {
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else {
            return false
        }
        let didInvalidateRestore = self.invalidateAuthCookieRestoration()
        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else {
            return false
        }
        let didClearLiveCookies = await self.clearLiveLoginSessionCookies(
            expectedGeneration: expectedGeneration
        )
        if !didInvalidateRestore || !didClearLiveCookies {
            self.logger.error("Failed to fully quarantine an invalid authentication-cookie restore")
        }
        return didInvalidateRestore && didClearLiveCookies
    }

    func clearLiveLoginSessionCookies(expectedGeneration: UInt64) async -> Bool {
        for _ in 0 ..< 3 {
            guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return false }
            let liveCookies = await self.dataStore.httpCookieStore.allCookies()
            for cookie in liveCookies where AuthCookieStorage.isLoginSessionCookie(cookie) {
                await self.dataStore.httpCookieStore.deleteCookie(cookie)
            }
            guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return false }
            let remainingCookies = await self.dataStore.httpCookieStore.allCookies()
            if !remainingCookies.contains(where: AuthCookieStorage.isLoginSessionCookie) {
                return true
            }
            await Task.yield()
        }

        guard self.canContinueAuthCookieOperation(expectedGeneration: expectedGeneration) else { return false }
        self.logger.error("Could not clear live login-session cookies from WebKit")
        return false
    }

    func canContinueAuthCookieOperation(expectedGeneration: UInt64) -> Bool {
        !Task.isCancelled && self.authCookieOperationFence.isCurrent(expectedGeneration)
    }
}

// MARK: - StartupCookieChoice

/// At launch: keep WebKit's own login cookies, or put the archive's in their place.
///
/// The archive is written a few seconds after WebKit's cookies change, so an app that is quit,
/// suspended or killed in between keeps an archive older than its jar. Google rotates the
/// session's `PSIDTS` cookies while YouTube is open and refuses the ones it has replaced: putting
/// such an archive back signs the account out. So when the jar holds the archive's own session
/// (the same `SID` and `SAPISID`, compared in memory only), every sign-in cookie the archive has,
/// and its rotating cookies none older than the archive's, the jar is kept. Anything else restores
/// the archive, as before.
enum StartupCookieChoice: Equatable, Sendable {
    case keepLive
    case restoreArchive(sameSession: Bool)

    /// The cookies that name the session; they don't rotate.
    static let identityCookieNames: Set<String> = ["SID", "SAPISID"]
    /// The cookies Google rotates while the session is used.
    static let rotatingCookieNames: Set<String> = ["__Secure-1PSIDTS", "__Secure-3PSIDTS"]

    static func make(live: [HTTPCookie], archived: [HTTPCookie], now: Date = Date()) -> Self {
        let liveAuth = live.filter { AuthCookieStorage.isValidAuthCookie($0, now: now) }
        let archivedAuth = archived.filter { AuthCookieStorage.isValidAuthCookie($0, now: now) }
        let liveIdentity = Self.identity(of: liveAuth)
        guard Self.identityCookieNames.isSubset(of: Set(liveIdentity.map(\.name))),
              liveIdentity == Self.identity(of: archivedAuth)
        else { return .restoreArchive(sameSession: false) }

        let liveRotating = Self.rotating(liveAuth)
        guard Self.rotatingCookieNames.isSubset(of: Set(liveRotating.keys.map(\.name))),
              // A jar that lost any of the archive's sign-in cookies doesn't replace it.
              Set(archivedAuth.map(Self.place)).isSubset(of: Set(liveAuth.map(Self.place)))
        else {
            return .restoreArchive(sameSession: true)
        }
        // A jar that is somehow behind the archive doesn't win, by any rotating cookie's expiry.
        for (place, archivedCookie) in Self.rotating(archivedAuth) {
            guard let liveCookie = liveRotating[place] else { return .restoreArchive(sameSession: true) }
            if let archivedExpiry = archivedCookie.expiresDate, let liveExpiry = liveCookie.expiresDate,
               liveExpiry < archivedExpiry
            {
                return .restoreArchive(sameSession: true)
            }
        }
        return .keepLive
    }

    private struct Place: Hashable {
        let name: String
        let domain: String
        let path: String
    }

    private struct IdentityCookie: Hashable {
        let place: Place
        let value: String

        var name: String {
            self.place.name
        }
    }

    private static func place(of cookie: HTTPCookie) -> Place {
        let domain = cookie.domain.lowercased().drop { $0 == "." }
        return Place(name: cookie.name, domain: String(domain), path: cookie.path)
    }

    private static func identity(of cookies: [HTTPCookie]) -> Set<IdentityCookie> {
        Set(cookies.filter { Self.identityCookieNames.contains($0.name) }.map { cookie in
            IdentityCookie(place: Self.place(of: cookie), value: cookie.value)
        })
    }

    private static func rotating(_ cookies: [HTTPCookie]) -> [Place: HTTPCookie] {
        var byPlace: [Place: HTTPCookie] = [:]
        for cookie in cookies where Self.rotatingCookieNames.contains(cookie.name) {
            byPlace[Self.place(of: cookie)] = cookie
        }
        return byPlace
    }
}
