import Foundation
import Testing
@testable import Specto

// MARK: - WebKitSessionSwitchTests

/// Replacing the signed-in session's cookies with another saved account's
/// (ADR-0070), on a real cookie jar kept in memory.
@Suite("Switching saved Google sessions", .serialized, .tags(.service))
@MainActor
struct WebKitSessionSwitchTests {
    @Test("The outgoing session is parked and the incoming one signed in")
    func switchReplacesTheSession() async throws {
        let webKit = WebKitManager.makeTestInstance()
        try await Self.signIn(webKit, as: "a")
        let incoming = try Self.archive(for: "b")
        let parked = InMemoryCookieArchiveBox()

        let result = await webKit.switchAuthSession(to: incoming) { outgoing in
            parked.store(outgoing)
            return true
        }

        #expect(result == .switched)
        #expect(Self.value(of: "SAPISID", in: parked.load()) == "mock-session-a")
        let cookies = await webKit.dataStore.httpCookieStore.allCookies()
        #expect(cookies.first { $0.name == "SAPISID" }?.value == "mock-session-b")
        #expect(cookies.first { $0.name == "SID" }?.value == "mock-sid-b")
        // The outgoing account's Google sign-in doesn't linger next to the new session.
        #expect(cookies.contains { $0.name == "LSID" } == false)
        #expect(cookies.first { $0.name == "PREF" }?.value == "mock-preference")
        #expect(await webKit.cookieArchiveQueue.persistedArchiveData() == incoming)
        #expect(await webKit.getSAPISID() == "mock-session-b")
        #expect(webKit.isSwitchingAuthSessions == false)
        _ = await webKit.clearAllData()
    }

    @Test("Nothing changes when the outgoing session can't be parked")
    func failedParkChangesNothing() async throws {
        let webKit = WebKitManager.makeTestInstance()
        try await Self.signIn(webKit, as: "a")

        let result = try await webKit.switchAuthSession(to: Self.archive(for: "b")) { _ in false }

        #expect(result == .unchanged)
        #expect(await webKit.getSAPISID() == "mock-session-a")
        #expect(await webKit.dataStore.httpCookieStore.allCookies().contains { $0.name == "LSID" })
        #expect(await webKit.cookieArchiveQueue.persistedArchiveData() == nil)
        _ = await webKit.clearAllData()
    }

    @Test("A session whose sign-in cookies expired changes nothing")
    func expiredSessionChangesNothing() async throws {
        let webKit = WebKitManager.makeTestInstance()
        try await Self.signIn(webKit, as: "a")
        let parked = InMemoryCookieArchiveBox()

        let result = try await webKit.switchAuthSession(to: Self.expiredArchive(for: "b")) { outgoing in
            parked.store(outgoing)
            return true
        }

        #expect(result == .unusable)
        #expect(parked.load() == nil)
        #expect(await webKit.getSAPISID() == "mock-session-a")
        #expect(await webKit.dataStore.httpCookieStore.allCookies().contains { $0.name == "LSID" })
        #expect(await webKit.cookieArchiveQueue.persistedArchiveData() == nil)
        #expect(webKit.isSwitchingAuthSessions == false)
        _ = await webKit.clearAllData()
    }

    @Test("A session that can't be read changes nothing")
    func unreadableSessionChangesNothing() async throws {
        let webKit = WebKitManager.makeTestInstance()
        try await Self.signIn(webKit, as: "a")

        let result = await webKit.switchAuthSession(to: Data("not a cookie archive".utf8)) { _ in true }

        #expect(result == .unusable)
        #expect(await webKit.getSAPISID() == "mock-session-a")
        #expect(await webKit.dataStore.httpCookieStore.allCookies().contains { $0.name == "LSID" })
        #expect(await webKit.cookieArchiveQueue.persistedArchiveData() == nil)
        _ = await webKit.clearAllData()
    }

    @Test("A sign-out that begins mid-switch leaves the signed-in session as it was")
    func signOutDuringSwitchChangesNothing() async throws {
        let webKit = WebKitManager.makeTestInstance()
        try await Self.signIn(webKit, as: "a")

        let result = try await webKit.switchAuthSession(to: Self.archive(for: "b")) { _ in
            // A sign-out invalidates the restore policy while the session is parked.
            _ = CookieArchiveRestorePolicy.invalidateAndAdvanceGeneration()
            return true
        }

        #expect(result == .unchanged)
        #expect(await webKit.getSAPISID() == "mock-session-a")
        #expect(await webKit.dataStore.httpCookieStore.allCookies().contains { $0.name == "LSID" })
        #expect(await webKit.cookieArchiveQueue.persistedArchiveData() == nil)
        _ = await webKit.clearAllData()
    }

    @Test("A signed-out jar switches without parking anything")
    func signedOutJarSwitches() async throws {
        let webKit = WebKitManager.makeTestInstance()
        let parked = InMemoryCookieArchiveBox()

        let result = try await webKit.switchAuthSession(to: Self.archive(for: "b")) { outgoing in
            parked.store(outgoing)
            return true
        }

        #expect(result == .switched)
        #expect(parked.load() == nil)
        #expect(await webKit.getSAPISID() == "mock-session-b")
        _ = await webKit.clearAllData()
    }

    // MARK: Helpers

    static func cookies(for account: String) throws -> [HTTPCookie] {
        try [
            self.cookie("SAPISID", "mock-session-\(account)", domain: ".youtube.com"),
            self.cookie("SID", "mock-sid-\(account)", domain: ".youtube.com"),
        ]
    }

    static func archive(for account: String) throws -> Data {
        let result = try AuthCookieStorage.makeArchiveResult(from: Self.cookies(for: account))
        guard case let .archive(data, _) = result else {
            Issue.record("Could not archive the test cookies")
            throw CancellationError()
        }
        return data
    }

    /// `account`'s cookies after they expired: the archive reads, but nobody
    /// can sign in with it.
    static func expiredArchive(for account: String) throws -> Data {
        let expired = Date().addingTimeInterval(-3600)
        let cookies = try [
            self.cookie("SAPISID", "mock-session-\(account)", domain: ".youtube.com", expires: expired),
            self.cookie("SID", "mock-sid-\(account)", domain: ".youtube.com", expires: expired),
        ]
        let cookieData = try cookies.map { cookie in
            var properties: [String: Any] = [:]
            for (key, value) in try #require(cookie.properties) {
                properties[key.rawValue] = value
            }
            return try NSKeyedArchiver.archivedData(withRootObject: properties, requiringSecureCoding: false)
        }
        return try NSKeyedArchiver.archivedData(withRootObject: cookieData as NSArray, requiringSecureCoding: true)
    }

    static func value(of name: String, in archive: Data?) -> String? {
        archive.flatMap { AuthCookieStorage.decodeCookies(from: $0).first { $0.name == name }?.value }
    }

    private static func signIn(_ webKit: WebKitManager, as account: String) async throws {
        let cookies = try Self.cookies(for: account) + [
            Self.cookie("LSID", "mock-login-\(account)", domain: ".google.com"),
            Self.cookie("PREF", "mock-preference", domain: ".youtube.com"),
        ]
        for cookie in cookies {
            await webKit.dataStore.httpCookieStore.setCookie(cookie)
        }
    }

    private static func cookie(
        _ name: String,
        _ value: String,
        domain: String,
        expires: Date = Date().addingTimeInterval(3600)
    ) throws -> HTTPCookie {
        try #require(HTTPCookie(properties: [
            .name: name,
            .value: value,
            .domain: domain,
            .path: "/",
            .expires: expires,
        ]))
    }
}

// MARK: - AddGoogleAccountSessionTests

/// The add-account sheet's own cookie jar (ADR-0070).
@Suite("Adding a Google account", .serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct AddGoogleAccountSessionTests {
    @Test("A settled sign-in comes back as the backup file's archive")
    func signInReturnsTheArchive() async throws {
        let session = AddGoogleAccountSession()
        for cookie in try WebKitSessionSwitchTests.cookies(for: "c") {
            await session.dataStore.httpCookieStore.setCookie(cookie)
        }
        let wait = Task { await session.waitForSignIn(pollInterval: .milliseconds(10)) }

        // Google's pages, such as a "stay signed in" prompt, still have the sheet waiting.
        session.pageDidFinishLoading(URL(string: "https://accounts.google.com/signin/continue"))
        // Nor does a host that only looks like YouTube Music's, or plain HTTP.
        session.pageDidFinishLoading(URL(string: "https://music.youtube.com.example.invalid/"))
        session.pageDidFinishLoading(URL(string: "http://music.youtube.com/"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(session.isFinishing == false)

        session.pageDidFinishLoading(URL(string: "https://music.youtube.com/"))
        let archive = await wait.value

        #expect(WebKitSessionSwitchTests.value(of: "SAPISID", in: archive) == "mock-session-c")
        #expect(session.isFinishing)
    }

    @Test("Closing the sheet stops waiting")
    func cancellationReturnsNothing() async {
        let session = AddGoogleAccountSession()
        let wait = Task { await session.waitForSignIn(pollInterval: .milliseconds(10)) }
        wait.cancel()

        #expect(await wait.value == nil)
        #expect(session.isFinishing == false)
    }
}
