import Foundation
import Testing
@testable import Specto

/// Mixes from the Guest's likes on YouTube Music (ADR-0071).
@Suite(.serialized, .tags(.api))
@MainActor
struct GuestMixesTests {
    /// Answers `next` with a radio of the given songs, or with the page a
    /// continuation names, and everything else with an empty object.
    private final class RadioServer: @unchecked Sendable {
        private struct Page {
            let ids: [String]
            let next: String?
        }

        private let lock = NSLock()
        private var radio = Page(ids: [], next: nil)
        private var continuations: [String: Page] = [:]
        private var requestedTokens: [String] = []

        func setRadio(_ videoIds: [String], next: String? = nil) {
            self.lock.withLock { self.radio = Page(ids: videoIds, next: next) }
        }

        func setContinuation(_ token: String, ids: [String], next: String?) {
            self.lock.withLock { self.continuations[token] = Page(ids: ids, next: next) }
        }

        var tokens: [String] {
            self.lock.withLock { self.requestedTokens }
        }

        func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
            else { throw URLError(.badURL) }
            guard url.path.hasSuffix("/next") else { return (response, Data("{}".utf8)) }
            let token = try HomeRefreshCacheTests.requestBody(from: request)["continuation"] as? String
            let page = self.lock.withLock { () -> Page in
                guard let token else { return self.radio }
                self.requestedTokens.append(token)
                return self.continuations[token] ?? Page(ids: [], next: nil)
            }
            var panel: [String: Any] = [
                "contents": page.ids.map { ["playlistPanelVideoRenderer": ["videoId": $0]] },
            ]
            if let next = page.next {
                panel["continuations"] = [["nextRadioContinuationData": ["continuation": next]]]
            }
            if token != nil {
                let body: [String: Any] = ["continuationContents": ["playlistPanelContinuation": panel]]
                return try (response, JSONSerialization.data(withJSONObject: body))
            }
            let body: [String: Any] = [
                "contents": [
                    "singleColumnMusicWatchNextResultsRenderer": [
                        "tabbedRenderer": [
                            "watchNextTabbedResultsRenderer": [
                                "tabs": [[
                                    "tabRenderer": [
                                        "content": [
                                            "musicQueueRenderer": ["content": ["playlistPanelRenderer": panel]],
                                        ],
                                    ],
                                ]],
                            ],
                        ],
                    ],
                ],
            ]
            return try (response, JSONSerialization.data(withJSONObject: body))
        }
    }

    private struct Harness {
        let client: YTMusicClient
        let library: GuestLibrary
        let session: URLSession
        let server: RadioServer
    }

    private func makeGuestHarness() async -> Harness {
        let webKitManager = WebKitManager.makeTestInstance()
        let authService = AuthService(webKitManager: webKitManager)
        await authService.checkLoginStatus()
        let session = MockURLProtocol.makeMockSession()
        let server = RadioServer()
        MockURLProtocol.setRequestHandler(for: session) { request in
            try server.respond(to: request)
        }
        let resolver = YTMusicAPIKeyResolver(session: session, environment: { name in
            name == YTMusicAPIKeyResolver.environmentVariable ? "mock-token" : nil
        })
        let library = GuestLibrary(store: GuestLibraryStore(directory: nil))
        let client = YTMusicClient(
            authService: authService,
            webKitManager: webKitManager,
            session: session,
            apiKeyResolver: resolver,
            guestLibrary: library
        )
        return Harness(client: client, library: library, session: session, server: server)
    }

    private static func song(_ id: String, artist: String) -> Song {
        Song(
            id: id,
            title: "Song \(id)",
            artists: [Artist(id: "artist-\(artist)", name: "Artist \(artist)")],
            album: nil,
            duration: 200,
            thumbnailURL: nil,
            videoId: id
        )
    }

    @Test("Seeds are one liked song per artist, newest first, moving on each day")
    func seedsRotateByDay() {
        let liked = [
            Self.song("s1", artist: "a"), Self.song("s2", artist: "a"),
            Self.song("s3", artist: "b"), Self.song("s4", artist: "c"),
            Self.song("s5", artist: "d"), Self.song("s6", artist: "e"),
        ]

        #expect(YTMusicClient.guestMixSeeds(from: liked, day: 0, limit: 10).map(\.videoId) == ["s1", "s3", "s4", "s5", "s6"])
        #expect(YTMusicClient.guestMixSeeds(from: liked, day: 0, limit: 2).map(\.videoId) == ["s1", "s3"])
        #expect(YTMusicClient.guestMixSeeds(from: liked, day: 1, limit: 2).map(\.videoId) == ["s4", "s5"])
        #expect(YTMusicClient.guestMixSeeds(from: liked, day: 2, limit: 2).map(\.videoId) == ["s6", "s1"])
        #expect(YTMusicClient.guestMixSeeds(from: liked, day: 2, limit: 2) == YTMusicClient.guestMixSeeds(from: liked, day: 2, limit: 2))
        #expect(YTMusicClient.guestMixSeeds(from: [], day: 3).isEmpty)
    }

    @Test("Home starts with the mixes shelf once the Guest likes a song")
    func homeShelf() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        #expect(harness.client.guestMixesSection() == nil)

        harness.library.setRating(.like, song: Self.song("liked1", artist: "a"))
        harness.library.setRating(.like, song: Self.song("liked2", artist: "b"))

        let section = try #require(harness.client.guestMixesSection())
        #expect(section.id == YTMusicClient.guestMixesSectionID)
        #expect(section.items.map(\.id) == ["song-liked2", "song-liked1"])

        let home = try await harness.client.getHome(forceRefresh: false)
        #expect(home.sections.first?.id == YTMusicClient.guestMixesSectionID)
    }

    @Test("The Guest's radio leaves out disliked songs but keeps the one it starts from")
    func radioWithoutDislikes() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.setRating(.dislike, song: Self.song("disliked", artist: "a"))
        harness.library.setRating(.dislike, song: Self.song("seed", artist: "b"))
        harness.server.setRadio(["seed", "kept1", "disliked", "kept2"])

        let radio = try await harness.client.getRadioQueue(videoId: "seed")
        #expect(radio.map(\.videoId) == ["seed", "kept1", "kept2"])

        let mix = try await harness.client.getMixQueue(playlistId: "RDEMplaceholder", startVideoId: nil)
        #expect(mix.songs.map(\.videoId) == ["kept1", "kept2"])
    }

    @Test("A mix page of disliked songs is skipped for the next one, a few pages at most")
    func mixSkipsDislikedPages() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.setRating(.dislike, song: Self.song("disliked1", artist: "a"))
        harness.library.setRating(.dislike, song: Self.song("disliked2", artist: "b"))

        // The first page and the next hold only dislikes.
        harness.server.setRadio(["disliked1"], next: "tok-2")
        harness.server.setContinuation("tok-2", ids: ["disliked2"], next: "tok-3")
        harness.server.setContinuation("tok-3", ids: ["kept1"], next: "tok-4")
        let mix = try await harness.client.getMixQueue(playlistId: "RDEMplaceholder", startVideoId: nil)
        #expect(mix.songs.map(\.videoId) == ["kept1"])
        #expect(mix.continuationToken == "tok-4")

        // So does a continuation.
        harness.server.setContinuation("tok-4", ids: ["disliked1", "disliked2"], next: "tok-5")
        harness.server.setContinuation("tok-5", ids: ["kept2"], next: nil)
        let more = try await harness.client.getMixQueueContinuation(continuationToken: "tok-4")
        #expect(more.songs.map(\.videoId) == ["kept2"])
        #expect(more.continuationToken == nil)

        // A run of such pages is followed only so far.
        let cap = YTMusicClient.guestMixSkippedPagesCap
        for index in 0 ... cap + 1 {
            harness.server.setContinuation("run-\(index)", ids: ["disliked1"], next: "run-\(index + 1)")
        }
        let run = try await harness.client.getMixQueueContinuation(continuationToken: "run-0")
        #expect(run.songs.isEmpty)
        #expect(run.continuationToken == "run-\(cap + 1)")
        #expect(harness.server.tokens.filter { $0.hasPrefix("run-") } == (0 ... cap).map { "run-\($0)" })
    }
}
