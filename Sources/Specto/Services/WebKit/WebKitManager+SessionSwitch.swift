import Foundation
import WebKit

// MARK: - AuthSessionSwitchResult

/// How replacing the signed-in Google session with another saved one ended.
enum AuthSessionSwitchResult: Equatable, Sendable {
    /// The incoming session is in the live cookie jar and the backup file.
    case switched
    /// Nothing changed: the outgoing session is still signed in.
    case unchanged
    /// Nothing changed, because the incoming session can't be signed in
    /// with: its saved copy can't be read, or its sign-in cookies have
    /// expired. Switching to it would fail the same way every time.
    case unusable
    /// The incoming session didn't take, and the outgoing one was put back.
    case rolledBack
    /// Neither session could be put in place, and the jar may hold either
    /// one, part of one, or none. The outgoing session's archive was parked
    /// before anything changed, so it can still be switched to.
    case failed
}

// MARK: - Google Session Switching

extension WebKitManager {
    /// Replaces the signed-in Google session with another one saved on this
    /// Mac (ADR-0070).
    ///
    /// Backups stop first, so the outgoing account's cookies can't land in the
    /// backup file once it holds the incoming account's. `park` gets the
    /// outgoing session's archive before anything changes; when it fails,
    /// nothing does. Then the backup file and the live login cookies are
    /// replaced, the way the launch restore replaces them.
    func switchAuthSession(
        to incoming: Data,
        park: @escaping @MainActor @Sendable (Data) -> Bool
    ) async -> AuthSessionSwitchResult {
        guard Self.isInstallableAuthSessionArchive(incoming) else {
            self.logger.error("The saved Google session can't be signed in with")
            return .unusable
        }
        // Only a sign-out advances it, so one that begins while this waits
        // stops the switch before anything is written.
        let restorePolicyGeneration = CookieArchiveRestorePolicy.generation
        guard self.canBeginAuthSessionSwitch else { return .unchanged }
        guard await self.waitForInitialCookieRestore() == .ready,
              self.canBeginAuthSessionSwitch,
              CookieArchiveRestorePolicy.generation == restorePolicyGeneration
        else { return .unchanged }

        self.isSwitchingAuthSessions = true
        defer { self.isSwitchingAuthSessions = false }
        let fence = self.authCookieOperationFence.generation

        // A backup that already read the outgoing cookies finishes before the
        // backup file changes hands.
        let pendingBackup = self.cookieDebounceTask
        let forcedBackup = self.forcedCookieBackupTask
        pendingBackup?.cancel()
        forcedBackup?.cancel()
        self.cookieDebounceTask = nil
        await pendingBackup?.value
        _ = await forcedBackup?.value
        guard self.canContinueAuthCookieOperation(expectedGeneration: fence) else { return .unchanged }

        let outgoing: Data?
        switch await self.currentAuthSessionArchive() {
        case let .archive(data):
            outgoing = data
        case .none:
            outgoing = nil
        case .unarchivable:
            self.logger.error("Could not archive the signed-in session before switching accounts")
            return .unchanged
        }
        guard self.canContinueAuthCookieOperation(expectedGeneration: fence) else { return .unchanged }
        if let outgoing, !park(outgoing) {
            self.logger.error("Could not save the signed-in session before switching accounts")
            return .unchanged
        }

        switch await self.installAuthSession(incoming, fence: fence, restorePolicyGeneration: restorePolicyGeneration) {
        case .installed:
            self.logger.notice("Switched to another saved Google session")
            return .switched
        case .refused:
            // Nothing was written: the outgoing session is still signed in.
            self.logger.error("The saved Google session was refused before anything changed")
            return .unchanged
        case .failed:
            break
        }
        self.logger.error("Could not switch to the saved Google session; putting the previous one back")
        if let outgoing,
           await self.installAuthSession(outgoing, fence: fence, restorePolicyGeneration: restorePolicyGeneration)
           == .installed
        {
            return .rolledBack
        }
        return .failed
    }

    private enum AuthSessionInstallResult {
        case installed
        /// Refused before the backup file or the jar changed.
        case refused
        /// Stopped after the backup file or the jar changed.
        case failed
    }

    /// Whether `installArchivedAuthCookies` can install `archiveData`: it
    /// decodes to unexpired auth cookies that include a primary sign-in
    /// cookie. The same checks, made before anything changes.
    private static func isInstallableAuthSessionArchive(_ archiveData: Data) -> Bool {
        let cookies = AuthCookieStorage.decodeCookies(from: archiveData)
        guard case .snapshot = CookieArchiveVerificationState.make(from: cookies) else { return false }
        return cookies.contains { cookie in
            AuthCookieStorage.isValidAuthCookie(cookie)
                && (cookie.name == "SAPISID" || cookie.name == "__Secure-3PAPISID")
        }
    }

    private var canBeginAuthSessionSwitch: Bool {
        !self.isSwitchingAuthSessions
            && !self.isClearingAuthCookies
            && !self.authCookieClearCoordinator.isBusy
            && !self.isPreparingLoginCookieBackup
            && self.activeLoginCookieBackupTransaction == nil
    }

    private enum OutgoingAuthSession {
        case archive(Data)
        /// Nobody is signed in.
        case none
        /// The jar has a session, but it couldn't be archived.
        case unarchivable
    }

    /// The signed-in session's auth cookies as an archive: from the live jar,
    /// or from the backup file when the jar has no primary session.
    private func currentAuthSessionArchive() async -> OutgoingAuthSession {
        let cookies = await self.dataStore.httpCookieStore.allCookies()
        switch AuthCookieStorage.makeArchiveResult(from: cookies.filter(AuthCookieStorage.isAuthCookie)) {
        case let .archive(data, _):
            return .archive(data)
        case .failure:
            // The backup file could hold an older session, or none: parking
            // that would lose this one.
            return .unarchivable
        case .noPrimarySession:
            return await self.cookieArchiveQueue.persistedArchiveData().map(OutgoingAuthSession.archive) ?? .none
        }
    }

    /// Makes `archiveData` the backup file's session, then the live jar's.
    private func installAuthSession(
        _ archiveData: Data,
        fence: UInt64,
        restorePolicyGeneration: UInt64
    ) async -> AuthSessionInstallResult {
        let cookieCount = AuthCookieStorage.decodeCookies(from: archiveData).count
        guard cookieCount > 0, self.canContinueAuthCookieOperation(expectedGeneration: fence) else {
            return .refused
        }
        switch await self.cookieArchiveQueue.replaceArchive(
            with: archiveData,
            cookieCount: cookieCount,
            restorePolicyGeneration: restorePolicyGeneration
        ) {
        case .replaced:
            break
        case .refused:
            return .refused
        case .failed:
            return .failed
        }
        guard await self.clearLiveLoginSessionCookies(expectedGeneration: fence) else { return .failed }
        let result = await self.installArchivedAuthCookies(archiveData, expectedGeneration: fence)
        self.recordCookieChange()
        return result == .installed ? .installed : .failed
    }
}
