import Foundation
import Testing
@testable import Specto

@Suite("SponsorBlock's marked parts of a video")
struct SponsorBlockTests {
    /// The shape of `GET /api/skipSegments/<hash prefix>`, as `swift run api-explorer sponsorblock`
    /// printed it on 2026-12-03: every video sharing the prefix, each with its marked parts.
    private static let answer = Data("""
    [
      {"videoID": "otherVideo1", "segments": [
        {"category": "sponsor", "actionType": "skip", "segment": [1.0, 2.0], "UUID": "a", "videoDuration": 10, "locked": 0, "votes": 1, "description": ""}
      ]},
      {"videoID": "0e3GPea1Tyg", "segments": [
        {"category": "sponsor", "actionType": "skip", "segment": [861.1, 869.8], "UUID": "s1", "videoDuration": 1541.241, "locked": 1, "votes": 39, "description": ""},
        {"category": "selfpromo", "actionType": "skip", "segment": [791.2, 798.5], "UUID": "p1", "videoDuration": 1541.241, "locked": 1, "votes": 28, "description": ""},
        {"category": "interaction", "actionType": "mute", "segment": [804, 806], "UUID": "m1", "videoDuration": 1541.241, "locked": 1, "votes": 23, "description": ""},
        {"category": "chapter", "actionType": "skip", "segment": [10, 20], "UUID": "c1", "videoDuration": 1541.241, "locked": 0, "votes": 0, "description": ""},
        {"category": "filler", "actionType": "skip", "segment": [50, 40], "UUID": "bad", "videoDuration": 1541.241, "locked": 0, "votes": 0, "description": ""}
      ]}
    ]
    """.utf8)

    @Test("The video is picked out of the answer for its hash prefix, skippable parts only")
    func picksTheVideoOutOfItsHashPrefix() {
        let segments = SponsorBlockParser.segments(from: Self.answer, videoId: "0e3GPea1Tyg")

        // In the video's order; a muted part, an unknown kind and a backwards range are left out.
        #expect(segments.map(\.id) == ["p1", "s1"])
        #expect(segments.map(\.category) == [.selfPromotion, .sponsor])
        #expect(segments.first?.start == 791.2)
        #expect(segments.first?.end == 798.5)
        #expect(segments.first?.videoDuration == 1541.241)
    }

    @Test("A video nobody marked, or an answer that isn't JSON, has no parts")
    func aVideoNobodyMarkedHasNoSegments() {
        #expect(SponsorBlockParser.segments(from: Self.answer, videoId: "dQw4w9WgXcQ").isEmpty)
        #expect(SponsorBlockParser.segments(from: Data("not json".utf8), videoId: "0e3GPea1Tyg").isEmpty)
    }

    @Test("The request names a hash prefix, never the video")
    func asksByHashPrefixSoTheVideoStaysPrivate() throws {
        // SHA-256("0e3GPea1Tyg") starts 46cb…, as the explorer printed.
        #expect(SponsorBlockClient.hashPrefix(for: "0e3GPea1Tyg") == "46cb")

        let request = try #require(SponsorBlockClient.request(videoId: "0e3GPea1Tyg", categories: [.sponsor, .intro]))
        let url = try #require(request.url)
        #expect(url.host == "sponsor.ajay.app")
        #expect(url.path == "/api/skipSegments/46cb")
        #expect(!url.absoluteString.contains("0e3GPea1Tyg"))
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.first { $0.name == "categories" }?.value == "[\"intro\",\"sponsor\"]")
        #expect(query.first { $0.name == "actionTypes" }?.value == "[\"skip\"]")
    }

    @Test("Marks made for a video of another length are not used")
    func marksOfACutVideoNoLongerFit() {
        let segment = SponsorBlockSegment(id: "s", category: .sponsor, start: 10, end: 20, videoDuration: 600)

        #expect(segment.fits(videoDuration: 600.8))
        #expect(!segment.fits(videoDuration: 540))
        // Nothing to compare against: trust the marks.
        #expect(segment.fits(videoDuration: 0))
        #expect(SponsorBlockSegment(id: "s", category: .sponsor, start: 10, end: 20).fits(videoDuration: 540))
    }
}
