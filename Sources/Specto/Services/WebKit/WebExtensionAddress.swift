import Foundation
import WebKit

/// The address Specto gives an extension: where its pages and files load from, and with it the
/// origin the extension runs as.
///
/// Left alone, WebKit makes one up for every context it creates: `webkit-extension://` and a
/// random identifier, under a scheme no extension knows.
///
/// An extension made for Safari knows it is in WebKit by the scheme Safari gives it. Under
/// `webkit-extension` uBlock Origin Lite took the app for Chrome. It skipped what it does to
/// get around WebKit's bugs, and it turned on strict blocking, which it leaves out in Safari
/// because WebKit cannot run it. Those rules it adds for the session, at every launch, and
/// they carry the extension's address.
///
/// WebKit builds all of an extension's blocking rules into one file, 90 MB and more for
/// uBlock Origin Lite, and builds it anew whenever the rules are not the ones it built last:
/// it keeps a hash of them. With session rules that came and went, they never were, and every
/// launch built the file twice. Under Safari's scheme there are no such session rules, and the
/// rules at launch are the ones built last, so WebKit takes the file it has.
///
/// The address stays new at every launch, as WebKit's own does. A page can learn the address
/// of an extension that serves it a file, as uBlock's redirect rules do; one that stayed would
/// let a site tell one install from another across launches. The built rules don't hold the
/// address: a redirect names a path in the extension, resolved when it happens.
enum WebExtensionAddress {
    /// The scheme Safari gives its extensions.
    static let scheme = "safari-web-extension"

    /// The address of the extension Specto keeps under `id` for this launch of the app.
    ///
    /// One per extension while the app runs, so a context loaded again keeps its origin, and a
    /// new one at the next launch.
    @MainActor
    static func baseURL(forExtensionId id: String) -> URL? {
        if let address = self.addresses[id] {
            return address
        }
        guard let address = Self.makeBaseURL(host: UUID().uuidString) else { return nil }
        self.addresses[id] = address
        return address
    }

    /// `safari-web-extension://<host>/`, or nothing for a host a URL can't have.
    static func makeBaseURL(host: String) -> URL? {
        let host = host.lowercased()
        guard !host.isEmpty,
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { return nil }
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = host
        components.path = "/"
        return components.url
    }

    /// Gives a context that is not loaded yet the identity Specto keeps for its extension, and
    /// its address for this launch.
    ///
    /// The identifier is what WebKit files the extension's storage under; a new one at every
    /// launch, WebKit's default, would lose it.
    @available(macOS 15.4, *)
    @MainActor
    static func apply(to context: WKWebExtensionContext, extensionId id: String) {
        context.uniqueIdentifier = id
        // WebKit stops the app over an address it will not take: one under a scheme it loads
        // pages from itself, or under one the app has not registered for extensions.
        guard !WKWebView.handlesURLScheme(self.scheme),
              let baseURL = Self.baseURL(forExtensionId: id)
        else { return }
        Self.registerScheme
        context.baseURL = baseURL
    }

    @MainActor private static var addresses: [String: URL] = [:]

    /// Tells WebKit, once, that extensions live under the scheme.
    @available(macOS 15.4, *)
    @MainActor
    private static let registerScheme: Void = WKWebExtension.MatchPattern.registerCustomURLScheme(WebExtensionAddress.scheme)
}
