import Foundation
import Testing
@testable import SpectoLink

@Suite("What the iPhone and Apple Watch send each other")
struct SpectoLinkTests {
    private static func cookie(
        name: String = "SAPISID",
        domain: String = ".youtube.com",
        expires: Date? = Date(timeIntervalSince1970: 2_000_000_000),
        secure: Bool = true,
        httpOnly: Bool = false
    ) throws -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: "test-cookie",
            .domain: domain,
            .path: "/",
        ]
        if let expires {
            properties[.expires] = expires
        }
        if secure {
            properties[.secure] = "TRUE"
        }
        if httpOnly {
            properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
        }
        return try #require(HTTPCookie(properties: properties))
    }

    @Test("A cookie comes back from a linked cookie as it went in")
    func cookieRoundTrip() throws {
        let original = try Self.cookie(httpOnly: true)
        let restored = try #require(LinkedCookie(original).httpCookie)

        #expect(restored.name == original.name)
        #expect(restored.value == original.value)
        #expect(restored.domain == original.domain)
        #expect(restored.path == original.path)
        #expect(restored.expiresDate == original.expiresDate)
        #expect(restored.isSecure)
        #expect(restored.isHTTPOnly)
    }

    @Test("A session cookie stays a session cookie")
    func sessionCookieRoundTrip() throws {
        let original = try Self.cookie(expires: nil, secure: false)
        let restored = try #require(LinkedCookie(original).httpCookie)

        #expect(restored.expiresDate == nil)
        #expect(!restored.isSecure)
        #expect(!restored.isHTTPOnly)
    }

    @Test("Only YouTube's and Google's cookies go to the Watch", arguments: [
        (".youtube.com", true),
        ("youtube.com", true),
        ("music.youtube.com", true),
        (".google.com", true),
        ("accounts.google.com", true),
        ("notyoutube.com", false),
        ("youtube.com.example.org", false),
        ("example.org", false),
    ])
    func carriedDomains(domain: String, isCarried: Bool) throws {
        #expect(try LinkedSession.carries(Self.cookie(domain: domain)) == isCarried)
    }

    @Test("A session survives the trip through a WatchConnectivity dictionary")
    func sessionRoundTrip() throws {
        let session = try LinkedSession(
            cookies: [LinkedCookie(Self.cookie())],
            brandAccountID: "brand-1",
            accountName: "Test Account",
            contentLanguage: "czech"
        )

        let message = SpectoLink.encode(session)
        let decoded = SpectoLink.decodeSession(from: message)

        #expect(decoded == .some(.some(session)))
        // WatchConnectivity only carries property-list values.
        #expect(PropertyListSerialization.propertyList(message, isValidFor: .binary))
    }

    @Test("Signing out on the iPhone reaches the Watch as an empty session")
    func signOut() {
        let decoded = SpectoLink.decodeSession(from: SpectoLink.encode(nil))

        #expect(decoded == .some(nil))
    }

    @Test("A session without cookies counts as signed out")
    func emptySessionIsSignOut() {
        let empty = LinkedSession(cookies: [], brandAccountID: nil, accountName: "Test Account", contentLanguage: nil)

        #expect(SpectoLink.decodeSession(from: SpectoLink.encode(empty)) == .some(nil))
    }

    @Test("A dictionary that carries no session changes nothing")
    func unrelatedMessage() {
        #expect(SpectoLink.decodeSession(from: [:]) == nil)
        #expect(SpectoLink.decodeSession(from: [SpectoLink.Key.version: SpectoLink.protocolVersion]) == nil)
    }

    @Test("A message from another protocol version is ignored")
    func otherProtocolVersion() {
        var message = SpectoLink.encode(nil)
        message[SpectoLink.Key.version] = SpectoLink.protocolVersion + 1

        #expect(SpectoLink.decodeSession(from: message) == nil)
    }

    @Test("Data that is not a session signs the Watch out instead of keeping a stale one")
    func corruptSession() {
        let message: [String: Any] = [
            SpectoLink.Key.version: SpectoLink.protocolVersion,
            SpectoLink.Key.session: Data("not json".utf8),
        ]

        #expect(SpectoLink.decodeSession(from: message) == .some(nil))
    }

    @Test("New cookies for the same sign-in are not another account")
    func rotatedCookiesKeepTheSignIn() throws {
        let signIn = try LinkedCookie(Self.cookie(name: "SAPISID"))
        var rotating = try LinkedCookie(Self.cookie(name: "SIDCC"))
        let before = LinkedSession(cookies: [signIn, rotating], brandAccountID: nil, accountName: "Test Account", contentLanguage: "en")
        rotating.value = "mock-token"
        let after = LinkedSession(cookies: [signIn, rotating], brandAccountID: nil, accountName: "Test Account", contentLanguage: "en")

        #expect(before != after)
        #expect(LinkedSession.isSameSignIn(before, after))
    }

    @Test("Another account, a brand account, a sign-in and a sign-out are each a new sign-in")
    func anotherSignInIsTold() throws {
        let session = try LinkedSession(
            cookies: [LinkedCookie(Self.cookie(name: "SAPISID"))],
            brandAccountID: nil,
            accountName: "Test Account",
            contentLanguage: "en"
        )
        var otherAccount = session
        otherAccount.cookies[0].value = "mock-token"
        var brandAccount = session
        brandAccount.brandAccountID = "brand-1"

        #expect(!LinkedSession.isSameSignIn(session, otherAccount))
        #expect(!LinkedSession.isSameSignIn(session, brandAccount))
        #expect(!LinkedSession.isSameSignIn(session, nil))
        #expect(!LinkedSession.isSameSignIn(nil, session))
        #expect(LinkedSession.isSameSignIn(nil, nil))
    }

    @Test("The answer to Play on iPhone says what came of it", arguments: [
        SpectoLink.PlayOutcome.playing, .waiting, .failed,
    ])
    func playOutcomeRoundTrip(outcome: SpectoLink.PlayOutcome) {
        #expect(SpectoLink.playOutcome(from: SpectoLink.playReply(outcome)) == outcome)
    }

    @Test("An answer that doesn't say what came of it gives no outcome")
    func playOutcomeMissing() {
        // What an iPhone app from before the outcome answered.
        #expect(SpectoLink.playOutcome(from: [:]) == nil)
        #expect(SpectoLink.playOutcome(from: [SpectoLink.Key.version: SpectoLink.protocolVersion]) == nil)
        #expect(SpectoLink.playOutcome(from: [
            SpectoLink.Key.version: SpectoLink.protocolVersion + 1,
            SpectoLink.Key.outcome: SpectoLink.PlayOutcome.playing.rawValue,
        ]) == nil)
        // An acknowledgement says that the outcome follows, not what it is.
        #expect(SpectoLink.playOutcome(from: SpectoLink.playAcknowledgement()) == nil)
    }

    @Test("The iPhone acknowledges Play on iPhone at once, and what came of it follows")
    func playAcknowledgement() {
        #expect(SpectoLink.outcomeFollows(in: SpectoLink.playAcknowledgement()))
        #expect(!SpectoLink.outcomeFollows(in: [:]))
        #expect(!SpectoLink.outcomeFollows(in: SpectoLink.playReply(.failed)))
        #expect(!SpectoLink.outcomeFollows(in: [
            SpectoLink.Key.version: SpectoLink.protocolVersion + 1,
            SpectoLink.Key.outcomeFollows: true,
        ]))
    }

    @Test("What came of Play on iPhone comes with its video", arguments: [
        SpectoLink.PlayOutcome.playing, .waiting, .failed,
    ])
    func playOutcomeMessageRoundTrip(outcome: SpectoLink.PlayOutcome) throws {
        let message = SpectoLink.playOutcomeMessage(outcome, videoID: "video-id")
        let received = try #require(SpectoLink.playOutcomeMessage(from: message))
        #expect(received.videoID == "video-id")
        #expect(received.outcome == outcome)
    }

    @Test("Other messages are not what came of Play on iPhone")
    func playOutcomeMessageOthers() {
        #expect(SpectoLink.playOutcomeMessage(from: [:]) == nil)
        #expect(SpectoLink.playOutcomeMessage(from: SpectoLink.playReply(.playing)) == nil)
        #expect(SpectoLink.playOutcomeMessage(from: SpectoLink.playAcknowledgement()) == nil)
        #expect(SpectoLink.playOutcomeMessage(from: SpectoLink.encode(nil)) == nil)
    }
}
