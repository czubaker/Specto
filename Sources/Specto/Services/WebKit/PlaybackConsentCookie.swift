import Foundation
import WebKit

/// The consent answer that keeps cookie-free playback away from Google's consent page.
///
/// In the EU, YouTube Music redirects a request without a consent answer to
/// `consent.youtube.com`, and the YouTube watch page covers itself with the
/// consent dialog, so neither plays. Guest playback runs in a fresh
/// `.nonPersistent()` store with no cookies at all, so every guest video and
/// song stopped there.
///
/// `SOCS=CAE=` is the answer the consent page stores after "Reject all": only
/// the cookies the service needs, no personalisation, no ad tracking. (`SOCS` is
/// a protobuf; field 1 = 1 is "reject all". `CAI`, field 1 = 2, is the
/// accept-all side, which a guest session must not answer for the user.)
enum PlaybackConsentCookie {
    static let name = "SOCS"
    static let value = "CAE="
    static let domain = ".youtube.com"

    /// How long the answer lasts: 400 days, the longest lifetime browsers keep.
    static let lifetime: TimeInterval = 400 * 24 * 60 * 60

    /// The cookie, for every YouTube host (`www`, `m`, `music`).
    static func make(now: Date = Date()) -> HTTPCookie? {
        HTTPCookie(properties: [
            .name: self.name,
            .value: self.value,
            .domain: self.domain,
            .path: "/",
            .secure: "TRUE",
            .expires: now.addingTimeInterval(self.lifetime),
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteLax.rawValue,
        ])
    }

    /// A cookie-free playback store that already carries the consent answer.
    ///
    /// The cookie is handed to WebKit before any web view uses the store. WebKit
    /// sends it to the network process ahead of the web content process the first
    /// load needs, so the first request already carries it.
    @MainActor
    static func makeCookieFreePlaybackDataStore() -> WKWebsiteDataStore {
        let store = WKWebsiteDataStore.nonPersistent()
        if let cookie = Self.make() {
            store.httpCookieStore.setCookie(cookie)
        }
        return store
    }
}
