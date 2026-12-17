import Foundation
import Testing
@testable import Specto

@Suite("Startup cookie choice", .serialized, .tags(.service))
@MainActor
struct StartupCookieChoiceTests {
    private static let now = Date()

    // MARK: - The decision

    @Test("The same session with its rotating cookies keeps the live jar")
    func sameSessionKeepsLive() throws {
        let archived = try Self.session(rotatedAt: 1000)
        let live = try Self.session(rotatedAt: 2000)
        #expect(StartupCookieChoice.make(live: live, archived: archived, now: Self.now) == .keepLive)
    }

    @Test("The same session, equally new, keeps the live jar")
    func equalSessionKeepsLive() throws {
        let cookies = try Self.session(rotatedAt: 1000)
        #expect(StartupCookieChoice.make(live: cookies, archived: cookies, now: Self.now) == .keepLive)
    }

    @Test("Another account's session restores the archive")
    func otherSessionRestoresArchive() throws {
        let archived = try Self.session(rotatedAt: 1000)
        let live = try Self.session(id: "mock-other-session", rotatedAt: 2000)
        #expect(
            StartupCookieChoice.make(live: live, archived: archived, now: Self.now)
                == .restoreArchive(sameSession: false)
        )
    }

    @Test("A live jar without a session restores the archive")
    func noLiveSessionRestoresArchive() throws {
        let archived = try Self.session(rotatedAt: 1000)
        let preference = try Self.cookie("PREF", "mock-preference", ".youtube.com")
        #expect(
            StartupCookieChoice.make(live: [preference], archived: archived, now: Self.now)
                == .restoreArchive(sameSession: false)
        )
    }

    @Test("A live jar with only part of the session's identity restores the archive")
    func partialIdentityRestoresArchive() throws {
        let archived = try Self.session(rotatedAt: 1000)
        let live = try Self.session(rotatedAt: 2000).filter { $0.name != "SID" }
        #expect(
            StartupCookieChoice.make(live: live, archived: archived, now: Self.now)
                == .restoreArchive(sameSession: false)
        )
    }

    @Test("An expired live identity cookie restores the archive")
    func expiredLiveIdentityRestoresArchive() throws {
        let archived = try Self.session(rotatedAt: 1000)
        let live = try Self.session(rotatedAt: 2000).map { cookie in
            cookie.name == "SAPISID"
                ? try Self.cookie("SAPISID", cookie.value, cookie.domain, expires: Self.now.addingTimeInterval(-60))
                : cookie
        }
        #expect(
            StartupCookieChoice.make(live: live, archived: archived, now: Self.now)
                == .restoreArchive(sameSession: false)
        )
    }

    @Test("The same session without its rotating cookies restores the archive")
    func missingRotatingCookiesRestoreArchive() throws {
        let archived = try Self.session(rotatedAt: 1000)
        let live = try Self.session(rotatedAt: 2000).filter { $0.name != "__Secure-3PSIDTS" }
        #expect(
            StartupCookieChoice.make(live: live, archived: archived, now: Self.now)
                == .restoreArchive(sameSession: true)
        )
    }

    @Test("The same session with older rotating cookies than the archive's restores the archive")
    func olderRotatingCookiesRestoreArchive() throws {
        let archived = try Self.session(rotatedAt: 2000)
        let live = try Self.session(rotatedAt: 1000)
        #expect(
            StartupCookieChoice.make(live: live, archived: archived, now: Self.now)
                == .restoreArchive(sameSession: true)
        )
    }

    @Test("Rotating cookies the archive has in a place the live jar lacks restore the archive")
    func archiveRotatingPlaceMissingLiveRestoresArchive() throws {
        let archived = try Self.session(rotatedAt: 1000)
            + [Self.cookie("__Secure-1PSIDTS", "mock-rotated-google", ".google.com", expires: Self.expiry(1000))]
        let live = try Self.session(rotatedAt: 2000)
        #expect(
            StartupCookieChoice.make(live: live, archived: archived, now: Self.now)
                == .restoreArchive(sameSession: true)
        )
    }

    @Test("A live jar that lost one of the archive's sign-in cookies restores the archive")
    func lostSignInCookieRestoresArchive() throws {
        let archived = try Self.session(rotatedAt: 1000)
        let live = try Self.session(rotatedAt: 2000).filter { $0.name != "__Secure-3PAPISID" }
        #expect(
            StartupCookieChoice.make(live: live, archived: archived, now: Self.now)
                == .restoreArchive(sameSession: true)
        )
    }

    // MARK: - At launch

    @Test("Launch keeps a newer live jar of the archive's session and rewrites the archive")
    func launchKeepsNewerLiveJar() async throws {
        let persisted = InMemoryCookieArchiveBox()
        let webKitManager = WebKitManager.makeTestInstance(cookieArchiveStorage: Self.storage(persisted))
        let archive = try #require(AuthCookieStorage.makeArchiveData(from: Self.session(rotatedAt: 1000)))
        persisted.store(archive.data)
        let live = try Self.session(rotatedAt: 2000)
            + [Self.cookie("LSID", "mock-live-login-state", ".google.com")]
        for cookie in live {
            await webKitManager.dataStore.httpCookieStore.setCookie(cookie)
        }

        let result = await webKitManager.restoreAuthCookiesFromBackup(
            expectedGeneration: webKitManager.authCookieOperationFence.generation
        )
        let cookies = await webKitManager.dataStore.httpCookieStore.allCookies()
        let rewritten = try AuthCookieStorage.decodeCookies(from: #require(persisted.load()))
        _ = await webKitManager.clearAllData()

        #expect(result == .ready)
        #expect(cookies.first { $0.name == "__Secure-1PSIDTS" }?.value == "mock-rotated-2000")
        #expect(cookies.contains { $0.name == "LSID" })
        #expect(rewritten.first { $0.name == "__Secure-1PSIDTS" }?.value == "mock-rotated-2000")
    }

    @Test("Launch restores the archive over a live jar of another session")
    func launchRestoresArchiveOverOtherSession() async throws {
        let persisted = InMemoryCookieArchiveBox()
        let webKitManager = WebKitManager.makeTestInstance(cookieArchiveStorage: Self.storage(persisted))
        let archive = try #require(AuthCookieStorage.makeArchiveData(from: Self.session(rotatedAt: 1000)))
        persisted.store(archive.data)
        for cookie in try Self.session(id: "mock-other-session", rotatedAt: 2000) {
            await webKitManager.dataStore.httpCookieStore.setCookie(cookie)
        }

        let result = await webKitManager.restoreAuthCookiesFromBackup(
            expectedGeneration: webKitManager.authCookieOperationFence.generation
        )
        let cookies = await webKitManager.dataStore.httpCookieStore.allCookies()
        let kept = persisted.load()
        _ = await webKitManager.clearAllData()

        #expect(result == .ready)
        #expect(cookies.first { $0.name == "SID" }?.value == "mock-session-sid")
        #expect(cookies.first { $0.name == "__Secure-1PSIDTS" }?.value == "mock-rotated-1000")
        #expect(kept == archive.data)
    }

    // MARK: - Leaving and quitting

    @Test("A flush writes a pending backup at once and leaves nothing pending")
    func flushWritesPendingBackup() async throws {
        let persisted = InMemoryCookieArchiveBox()
        let webKitManager = WebKitManager.makeTestInstance(cookieArchiveStorage: Self.storage(persisted))
        let store = webKitManager.dataStore.httpCookieStore
        for cookie in try Self.session(rotatedAt: 3000) {
            await store.setCookie(cookie)
        }
        // WebKit tells its observer of each change a moment later; let those settle first.
        try await Task.sleep(for: .milliseconds(300))
        webKitManager.handleObservedCookieChange(in: store)
        #expect(webKitManager.hasPendingCookieBackup)

        await webKitManager.flushPendingCookieBackup(within: .seconds(5))
        let written = persisted.load().map(AuthCookieStorage.decodeCookies(from:)) ?? []
        let isPending = webKitManager.hasPendingCookieBackup
        _ = await webKitManager.clearAllData()

        #expect(!isPending)
        #expect(written.first { $0.name == "__Secure-1PSIDTS" }?.value == "mock-rotated-3000")
    }

    @Test("A flush with nothing pending writes nothing")
    func flushWithoutPendingBackupWritesNothing() async {
        let persisted = InMemoryCookieArchiveBox()
        let webKitManager = WebKitManager.makeTestInstance(cookieArchiveStorage: Self.storage(persisted))

        await webKitManager.flushPendingCookieBackup(within: .seconds(5))

        #expect(!webKitManager.hasPendingCookieBackup)
        #expect(persisted.load() == nil)
    }

    // MARK: - Cookies

    /// A signed-in session: the identity on both domains, the rotating cookies on YouTube's.
    private static func session(id: String = "mock-session", rotatedAt rotation: Int) throws -> [HTTPCookie] {
        try [
            self.cookie("SID", "\(id)-sid", ".youtube.com"),
            self.cookie("SID", "\(id)-sid", ".google.com"),
            self.cookie("SAPISID", "\(id)-sapisid", ".youtube.com"),
            self.cookie("SAPISID", "\(id)-sapisid", ".google.com"),
            self.cookie("__Secure-3PAPISID", "\(id)-3papisid", ".youtube.com"),
            self.cookie("__Secure-1PSIDTS", "mock-rotated-\(rotation)", ".youtube.com", expires: self.expiry(rotation)),
            self.cookie("__Secure-3PSIDTS", "mock-rotated-\(rotation)", ".youtube.com", expires: self.expiry(rotation)),
        ]
    }

    private static func expiry(_ rotation: Int) -> Date {
        self.now.addingTimeInterval(86400 + Double(rotation))
    }

    private static func cookie(
        _ name: String,
        _ value: String,
        _ domain: String,
        expires: Date? = nil
    ) throws -> HTTPCookie {
        try #require(HTTPCookie(properties: [
            .name: name,
            .value: value,
            .domain: domain,
            .path: "/",
            .expires: expires ?? self.now.addingTimeInterval(3600),
        ]))
    }

    private static func storage(_ persisted: InMemoryCookieArchiveBox) -> CookieArchiveStorage {
        CookieArchiveStorage(
            save: { data, _ in
                persisted.store(data)
                return true
            },
            loadResult: {
                persisted.load().map(CookieArchiveLoadResult.data) ?? .notFound
            },
            delete: {
                persisted.store(nil)
                return true
            }
        )
    }
}
