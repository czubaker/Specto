import Foundation
import Testing
import WebKit
@testable import Specto

/// Guest playback must reach the player, not Google's EU consent page.
@Suite(.serialized, .tags(.service))
@MainActor
struct PlaybackConsentCookieTests {
    @Test("The consent cookie is the reject-all answer for every YouTube host")
    func cookieAttributes() throws {
        let now = Date()
        let cookie = try #require(PlaybackConsentCookie.make(now: now))

        #expect(cookie.name == "SOCS")
        // "Reject all", never the accept-all answer (`CAI`, `CAISAiAD`).
        #expect(cookie.value == "CAE=")
        #expect(cookie.domain == ".youtube.com")
        #expect(cookie.path == "/")
        #expect(cookie.isSecure)
        #expect(!cookie.isSessionOnly)
        #expect(cookie.sameSitePolicy == .sameSiteLax)
        // Foundation caps a cookie's lifetime at 400 days from the real clock.
        let expires = try #require(cookie.expiresDate)
        #expect(expires.timeIntervalSince(now) > 399 * 24 * 60 * 60)
        #expect(expires.timeIntervalSince(now) <= 400 * 24 * 60 * 60 + 5)
    }

    @Test("A cookie-free playback store already carries the consent cookie")
    func cookieFreeStoreCarriesConsentCookie() async throws {
        let store = PlaybackConsentCookie.makeCookieFreePlaybackDataStore()

        #expect(!store.isPersistent)
        let cookies = await store.httpCookieStore.allCookies()
        #expect(cookies.count == 1)
        let consent = try #require(cookies.first { $0.name == PlaybackConsentCookie.name })
        #expect(consent.value == PlaybackConsentCookie.value)
        #expect(consent.domain == PlaybackConsentCookie.domain)
        #expect(consent.isSecure)
    }

    @Test("The guest YouTube watch page store carries the consent cookie")
    func youtubeWatchGuestStoreCarriesConsentCookie() async {
        let watch = YouTubeWatchWebView.shared
        watch.tearDown()
        defer { watch.tearDown() }

        let webKitManager = WebKitManager.makeTestInstance()
        let webView = watch.getWebView(
            webKitManager: webKitManager,
            playerService: YouTubePlayerService(webKitManager: webKitManager, playbackController: watch),
            usesCookieFreeDataStore: true
        )

        let store = webView.configuration.websiteDataStore
        #expect(store !== webKitManager.dataStore)
        let cookies = await store.httpCookieStore.allCookies()
        #expect(cookies.contains { $0.name == "SOCS" && $0.value == "CAE=" })
    }

    @Test("The guest YouTube Music player store carries the consent cookie")
    func musicGuestStoreCarriesConsentCookie() async {
        let singleton = SingletonPlayerWebView.shared
        singleton.tearDown()
        singleton.currentVideoId = nil
        defer {
            singleton.tearDown()
            singleton.currentVideoId = nil
        }

        let playerService = PlayerService()
        playerService.setYTMusicClient(MockYTMusicClient())
        let webKitManager = WebKitManager.makeTestInstance()
        let webView = singleton.getWebView(
            webKitManager: webKitManager,
            playerService: playerService,
            usesCookieFreeDataStore: true
        )

        let store = webView.configuration.websiteDataStore
        #expect(store !== webKitManager.dataStore)
        let cookies = await store.httpCookieStore.allCookies()
        #expect(cookies.contains { $0.name == "SOCS" && $0.value == "CAE=" })
    }
}
