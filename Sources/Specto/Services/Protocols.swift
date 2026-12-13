import Foundation

// MARK: - WebKitManagerProtocol

/// Protocol defining the interface for WebKit cookie and data management.
/// Enables dependency injection and mocking for tests.
@MainActor
protocol WebKitManagerProtocol: AnyObject, Sendable {
    /// Retrieves all cookies from the HTTP cookie store.
    func getAllCookies() async -> [HTTPCookie]

    /// Gets cookies for a specific domain.
    func getCookies(for domain: String) async -> [HTTPCookie]

    /// Builds a Cookie header string for the given domain.
    func cookieHeader(for domain: String) async -> String?

    /// Retrieves the SAPISID cookie value used for authentication.
    func getSAPISID() async -> String?

    /// Checks if the required authentication cookies exist.
    func hasAuthCookies() async -> Bool

    /// Synchronously persists sign-out intent before asynchronous draining begins.
    @discardableResult
    func invalidateAuthCookieRestoration() -> Bool

    /// Clears only authentication cookies from WebKit and persisted storage.
    /// Returns whether the persisted backup was durably invalidated.
    @discardableResult
    func clearAuthCookies() async -> Bool

    /// Clears all website data (cookies, cache, etc.).
    /// Returns whether the persisted backup was durably invalidated.
    @discardableResult
    func clearAllData() async -> Bool

    /// Forces an immediate backup of all YouTube/Google cookies.
    /// Returns whether the latest snapshot is durably available.
    func forceBackupCookies() async -> Bool

    /// Whether the latest transaction setup failed to restore its prior durable state.
    var loginCookieBackupSetupRequiresCleanup: Bool { get }

    /// Starts a login-cookie transaction before the login WebView can mutate
    /// authentication cookies, preserving the previous restorable archive.
    func beginLoginCookieBackup() async -> CookieBackupTransaction?

    /// Clears live login cookies for reauthentication inside an active login
    /// transaction, leaving the archive for rollback.
    func clearLiveLoginCookies(for transaction: CookieBackupTransaction) async -> Bool

    /// Persists a fresh stable snapshot for the active login transaction while
    /// keeping startup restoration disabled.
    func refreshLoginCookieBackup(_ transaction: CookieBackupTransaction) async -> Bool

    /// Whether this manager and its archive queue still own the transaction.
    func isLoginCookieBackupActive(_ transaction: CookieBackupTransaction) async -> Bool

    /// Whether the current stable login-cookie snapshot differs from the
    /// transaction's pre-login baseline.
    func hasLoginCookieSnapshotChanged(_ transaction: CookieBackupTransaction) async -> Bool

    /// Makes a prepared login-cookie backup eligible for startup restoration.
    @discardableResult
    func commitLoginCookieBackup(
        _ transaction: CookieBackupTransaction
    ) async -> String?

    /// Finishes a committed login transaction after AuthService publishes the
    /// matching authenticated identity.
    @discardableResult
    func finalizeLoginCookieBackup(
        _ transaction: CookieBackupTransaction
    ) async -> String?

    /// Disables restoration for a transaction before account work drains.
    func prepareLoginCookieBackupRollback(
        _ transaction: CookieBackupTransaction
    ) async -> Bool

    /// Restores the prior archive and restoration policy after a cancelled or
    /// superseded login attempt.
    func rollbackLoginCookieBackup(
        _ transaction: CookieBackupTransaction
    ) async -> CookieBackupRollbackResult

    /// Waits for startup restoration, retrying temporary storage failures.
    /// Only a failed restore requires destructive cleanup; unavailability preserves state.
    func waitForInitialCookieRestore() async -> CookieRestoreResult

    /// Logs all authentication-related cookies for debugging.
    func logAuthCookies() async

    /// Replaces the signed-in Google session with another one saved on this
    /// Mac. `park` gets the outgoing session's archive before anything changes
    /// (ADR-0070).
    func switchAuthSession(
        to incoming: Data,
        park: @escaping @MainActor @Sendable (Data) -> Bool
    ) async -> AuthSessionSwitchResult

    /// Switches the shared session's active delegated identity to the account
    /// reached by `signinURL`, verifying via `ytcfg.DATASYNC_ID`. Throws if the
    /// switch cannot be verified.
    func switchSessionIdentity(to signinURL: URL, expectedBrandId: String?) async throws
}

// MARK: - AuthServiceProtocol

/// Protocol defining the interface for authentication operations.
/// Enables dependency injection and mocking for tests.
@MainActor
protocol AuthServiceProtocol: AnyObject, Sendable {
    /// Current authentication state.
    var state: AuthService.State { get }

    /// Flag indicating whether re-authentication is needed.
    var needsReauth: Bool { get set }

    /// Local identity of the currently presented login attempt.
    var activeLoginAttemptID: LoginAttemptID? { get }

    /// Whether a failed login cleanup must be retried before another sign-in.
    var loginCleanupRequired: Bool { get }

    /// Whether failed-login cleanup still owns the account boundary.
    var isLoginCleanupInProgress: Bool { get }

    /// Changes synchronously whenever an explicit sign-out begins.
    var signOutSequence: UInt64 { get }

    /// Records whether the failed-login cleanup still needs a retry.
    func setLoginCleanupRequired(_ required: Bool)

    /// Starts the login flow by presenting the login sheet.
    func startLogin()

    /// Checks if the user is logged in based on existing cookies.
    func checkLoginStatus() async

    /// Called when a session expires (e.g., 401/403 from API).
    func sessionExpired()

    /// Signs out the user by clearing all cookies and data.
    @discardableResult
    func signOut() async -> Bool

    /// Commits a login after account-scoped work has drained.
    /// Returns false when cancellation, sign-out, or a newer login attempt supersedes it.
    func completeLoginAfterDraining(
        expectedAttemptID: LoginAttemptID,
        persistBeforeCommit: @escaping @MainActor @Sendable () async -> String?,
        persistFinalSession: @escaping @MainActor @Sendable () async -> String?,
        willPublishLogin: @escaping @MainActor @Sendable () -> Void
    ) async -> Bool

    /// Resolves a login-cookie rollback while the account mutation boundary is held.
    func resolveLoginRollbackAfterDraining(
        expectedAttemptID: LoginAttemptID?,
        prepareRollback: @escaping @MainActor @Sendable () async -> Bool,
        rollback: @escaping @MainActor @Sendable (_ forceCleanup: Bool) async -> CookieBackupRollbackResult
    ) async -> CookieBackupRollbackResult

    /// Fences and drains a published or pending login before cookie cleanup,
    /// then applies the cleanup result only while that boundary remains current.
    func clearFailedLoginAfterDraining(
        expectedAttemptID: LoginAttemptID,
        expectedSignOutSequence: UInt64,
        clearCookies: @escaping @MainActor @Sendable () async -> Bool
    ) async -> Bool?
}
