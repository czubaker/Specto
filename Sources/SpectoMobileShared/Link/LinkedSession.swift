import Foundation

// MARK: - LinkedSession

/// What the iPhone hands the Apple Watch so the Watch can talk to YouTube by itself.
///
/// The Watch has no web view to sign in with. The iPhone app, which has one, sends its Google
/// session cookies over WatchConnectivity, which encrypts what it carries between paired devices.
struct LinkedSession: Codable, Equatable, Sendable {
    /// The cookies YouTube's API needs: the ones for `youtube.com` and `google.com`.
    var cookies: [LinkedCookie]

    /// The brand account picked on the iPhone; nil for the Google account itself.
    var brandAccountID: String?

    /// The account's name, for the Watch's own screens.
    var accountName: String?

    /// The content language picked on the iPhone (`SettingsManager.ContentLanguage`).
    var contentLanguage: String?

    var isEmpty: Bool {
        self.cookies.isEmpty
    }
}

// MARK: - LinkedCookie

/// One cookie, as plain values: `HTTPCookie` itself is not `Codable`.
struct LinkedCookie: Codable, Equatable, Sendable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Date?
    var isSecure: Bool
    var isHTTPOnly: Bool

    init(_ cookie: HTTPCookie) {
        self.name = cookie.name
        self.value = cookie.value
        self.domain = cookie.domain
        self.path = cookie.path
        self.expires = cookie.expiresDate
        self.isSecure = cookie.isSecure
        self.isHTTPOnly = cookie.isHTTPOnly
    }

    var httpCookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: self.name,
            .value: self.value,
            .domain: self.domain,
            .path: self.path,
        ]
        if let expires = self.expires {
            properties[.expires] = expires
        }
        if self.isSecure {
            properties[.secure] = "TRUE"
        }
        if self.isHTTPOnly {
            properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
        }
        return HTTPCookie(properties: properties)
    }
}

extension LinkedSession {
    /// The cookies a sign-in keeps for as long as it lasts. Google replaces the others every few
    /// minutes.
    private static let signInCookieNames: Set = ["SAPISID", "__Secure-1PAPISID", "__Secure-3PAPISID", "SID"]

    /// Whether two sessions are one account's one sign-in, whatever else differs between them.
    static func isSameSignIn(_ first: LinkedSession?, _ second: LinkedSession?) -> Bool {
        guard let first, let second else { return first == nil && second == nil }
        return first.brandAccountID == second.brandAccountID && first.signInCookies == second.signInCookies
    }

    private var signInCookies: [String: String] {
        var values: [String: String] = [:]
        for cookie in self.cookies where Self.signInCookieNames.contains(cookie.name) {
            values[cookie.name + " " + cookie.domain] = cookie.value
        }
        return values
    }

    /// Whether a cookie belongs in a linked session: YouTube's API reads the `youtube.com` ones,
    /// and Google's sign-in cookies ride along so the session stays one piece.
    static func carries(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.lowercased()
        return ["youtube.com", "google.com"].contains { domain == $0 || domain.hasSuffix("." + $0) }
    }
}
