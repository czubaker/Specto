import Foundation
import Synchronization
import Testing
@testable import Specto

// MARK: - WatchReportFixture

private enum WatchReportFixture {
    static let videoId = "testVideo01"
    /// The parameters YouTube was seen to give (2026-12-11), with made-up values. Two of them are
    /// escaped the way a token can be.
    static let query = "cl=1&docid=testVideo01&ei=mock-token&fexp=1%2C2&ns=yt&plid=mock&el=detailpage&len=46&of=mock&uga=m&vm=mock%2Btoken%3D"

    static func player(
        playback: String? = "https://s.youtube.com/api/stats/playback?\(query)",
        watchtime: String? = "https://s.youtube.com/api/stats/watchtime?\(query)"
    ) -> [String: Any] {
        var tracking: [String: Any] = [:]
        if let playback {
            tracking["videostatsPlaybackUrl"] = ["baseUrl": playback]
        }
        if let watchtime {
            tracking["videostatsWatchtimeUrl"] = ["baseUrl": watchtime]
        }
        return ["playabilityStatus": ["status": "OK"], "playbackTracking": tracking]
    }

    static func report(player: [String: Any] = WatchReportFixture.player()) -> YouTubeWatchReport? {
        YouTubeWatchReport(player: player, videoId: self.videoId, accountGeneration: 7, playbackNonce: "mock-nonce")
    }

    static func parameters(of url: URL?) -> [String: [String]] {
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(grouping: items, by: \.name).mapValues { $0.compactMap(\.value) }
    }
}

// MARK: - YouTubeWatchReportTests

@Suite("YouTube watch report", .tags(.api))
struct YouTubeWatchReportTests {
    @Test("A player answer's two addresses make a report")
    func readsTheAddresses() throws {
        let report = try #require(WatchReportFixture.report())
        #expect(report.videoId == WatchReportFixture.videoId)
        #expect(report.playbackURL.path == "/api/stats/playback")
        #expect(report.watchtimeURL?.path == "/api/stats/watchtime")
        #expect(report.length == 46)
        #expect(report.accountGeneration == 7)
    }

    @Test("The playback request adds its own parameters and leaves YouTube's as written")
    func playbackRequest() throws {
        let url = try #require(WatchReportFixture.report()?.playbackRequestURL)
        let parameters = WatchReportFixture.parameters(of: url)
        #expect(parameters["ver"] == ["2"])
        #expect(parameters["cpn"] == ["mock-nonce"])
        #expect(parameters["cmt"] == ["0"])
        #expect(parameters["el"] == ["detailpage"])
        #expect(parameters["docid"] == [WatchReportFixture.videoId])
        #expect(url.absoluteString.contains("fexp=1%2C2"))
        #expect(url.absoluteString.contains("vm=mock%2Btoken%3D"))
    }

    @Test("A parameter the address already has is replaced, not said twice")
    func replacesItsOwnParameters() throws {
        let playback = "https://s.youtube.com/api/stats/playback?ver=1&cpn=theirs&\(WatchReportFixture.query)"
        let report = try #require(WatchReportFixture.report(player: WatchReportFixture.player(playback: playback)))
        let parameters = WatchReportFixture.parameters(of: report.playbackRequestURL)
        #expect(parameters["ver"] == ["2"])
        #expect(parameters["cpn"] == ["mock-nonce"])
    }

    @Test(
        "The watch-time request says how far the video got, no further than it is long",
        arguments: [(12.3456, "12.346"), (100, "46.000"), (-3, "0.000"), (0, "0.000")]
    )
    func watchtimeRequest(seconds: Double, expected: String) throws {
        let url = try #require(WatchReportFixture.report()?.watchtimeRequestURL(seconds: seconds))
        let parameters = WatchReportFixture.parameters(of: url)
        #expect(url.path == "/api/stats/watchtime")
        #expect(parameters["st"] == ["0"])
        #expect(parameters["et"] == [expected])
        #expect(parameters["cmt"] == [expected])
        #expect(parameters["cpn"] == ["mock-nonce"])
        #expect(parameters["ver"] == ["2"])
    }

    @Test("A live stream's addresses say it has no length, and its watch time is not cut to one")
    func liveStream() throws {
        // As YouTube gives them for a stream that is live (2026-12-12): `live` beside `len=0`.
        let live = WatchReportFixture.query.replacingOccurrences(of: "len=46", with: "live=dvr&len=0")
        let player = WatchReportFixture.player(
            playback: "https://s.youtube.com/api/stats/playback?\(live)",
            watchtime: "https://s.youtube.com/api/stats/watchtime?\(live)"
        )
        let report = try #require(WatchReportFixture.report(player: player))
        #expect(report.length == nil)
        let parameters = WatchReportFixture.parameters(of: report.watchtimeRequestURL(seconds: 754.5))
        #expect(parameters["et"] == ["754.500"])
    }

    @Test("No watch-time request without a number or without its address")
    func noWatchtimeRequest() throws {
        #expect(WatchReportFixture.report()?.watchtimeRequestURL(seconds: .nan) == nil)
        #expect(WatchReportFixture.report()?.watchtimeRequestURL(seconds: .infinity) == nil)
        let report = try #require(WatchReportFixture.report(player: WatchReportFixture.player(watchtime: nil)))
        #expect(report.watchtimeRequestURL(seconds: 10) == nil)
    }

    @Test(
        "An address that is not where YouTube puts it, or names another video, makes no report",
        arguments: [
            "http://s.youtube.com/api/stats/playback?\(WatchReportFixture.query)",
            "https://www.youtube.com/api/stats/playback?\(WatchReportFixture.query)",
            "https://s.youtube.com.example.com/api/stats/playback?\(WatchReportFixture.query)",
            "https://example.com/api/stats/playback?\(WatchReportFixture.query)",
            "https://s.youtube.com:8443/api/stats/playback?\(WatchReportFixture.query)",
            "https://user@s.youtube.com/api/stats/playback?\(WatchReportFixture.query)",
            "https://s.youtube.com/api/stats/qoe?\(WatchReportFixture.query)",
            "https://s.youtube.com/api/stats/watchtime?\(WatchReportFixture.query)",
            "https://s.youtube.com/api/stats/playback?cl=1&docid=otherVideo1&len=46",
            "https://s.youtube.com/api/stats/playback?cl=1&len=46",
            "not an address",
        ]
    )
    func refusesOtherAddresses(playback: String) {
        #expect(WatchReportFixture.report(player: WatchReportFixture.player(playback: playback)) == nil)
    }

    @Test("No report without the playback address")
    func needsThePlaybackAddress() {
        #expect(WatchReportFixture.report(player: WatchReportFixture.player(playback: nil)) == nil)
        #expect(WatchReportFixture.report(player: ["playabilityStatus": ["status": "UNPLAYABLE"]]) == nil)
    }

    @Test("A watch-time address that is somewhere else is left out, and the report stands")
    func leavesOutAStrayWatchtimeAddress() throws {
        let player = WatchReportFixture.player(watchtime: "https://example.com/api/stats/watchtime?\(WatchReportFixture.query)")
        let report = try #require(WatchReportFixture.report(player: player))
        #expect(report.watchtimeURL == nil)
    }

    @Test("A playback's name is sixteen characters of YouTube's alphabet")
    func playbackNonce() {
        let nonce = YouTubeWatchReport.makePlaybackNonce()
        let alphabet = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        #expect(nonce.count == 16)
        #expect(nonce.allSatisfy(alphabet.contains))
    }
}

// MARK: - YouTubeWatchReportClientTests

/// What `YouTubeClient` sends for a watch report, against a network that only writes down what
/// it is asked.
@Suite("YouTube watch report requests", .serialized, .tags(.api))
@MainActor
struct YouTubeWatchReportClientTests {
    private struct Asked {
        let method: String
        let url: URL
        let cookie: String?
        let authorization: String?
    }

    private final class RecordingProtocol: URLProtocol {
        static let asked = Mutex<[Asked]>([])
        static let playerAnswer = Mutex<Data>(Data())
        static let reportStatus = Mutex<Int>(204)

        static func reset(player: [String: Any], reportStatus: Int = 204) throws {
            let data = try JSONSerialization.data(withJSONObject: player)
            self.asked.withLock { $0.removeAll() }
            self.playerAnswer.withLock { $0 = data }
            self.reportStatus.withLock { $0 = reportStatus }
        }

        override static func canInit(with _: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            guard let url = self.request.url else { return }
            Self.asked.withLock {
                $0.append(Asked(
                    method: self.request.httpMethod ?? "",
                    url: url,
                    cookie: self.request.value(forHTTPHeaderField: "Cookie"),
                    authorization: self.request.value(forHTTPHeaderField: "Authorization")
                ))
            }
            let isPlayer = url.path.hasSuffix("/youtubei/v1/player")
            let status = isPlayer ? 200 : Self.reportStatus.withLock { $0 }
            if (300 ..< 400).contains(status), url.host == YouTubeWatchReport.host {
                self.redirect(from: url, status: status)
                return
            }
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if isPlayer {
                self.client?.urlProtocol(self, didLoad: Self.playerAnswer.withLock { $0 })
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }

        /// A redirect to another host, offered the way a protocol offers one: the session decides
        /// whether to go on, and this load ends either way. The request it would go on with
        /// keeps the first one's headers, as the system's own would.
        private func redirect(from url: URL, status: Int) {
            let headers = ["Location": Self.elsewhere.absoluteString]
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else { return }
            var onward = self.request
            onward.url = Self.elsewhere
            self.client?.urlProtocol(self, wasRedirectedTo: onward, redirectResponse: response)
            self.client?.urlProtocol(self, didFailWithError: CocoaError(.userCancelled))
        }

        static let elsewhere = URL(string: "https://example.com/elsewhere") ?? URL(fileURLWithPath: "/")

        override func stopLoading() {}
    }

    private func makeClient() async throws -> YouTubeClient {
        APICache.shared.invalidateAll()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingProtocol.self]
        let webKitManager = WebKitManager.makeTestInstance()
        let authCookie = try #require(HTTPCookie(properties: [
            .name: "__Secure-3PAPISID",
            .value: "mock-token",
            .domain: ".youtube.com",
            .path: "/",
        ]))
        await webKitManager.dataStore.httpCookieStore.setCookie(authCookie)
        let authService = AuthService(webKitManager: webKitManager)
        authService.completeLogin(sapisid: "mock-token")
        return YouTubeClient(authService: authService, webKitManager: webKitManager, session: URLSession(configuration: configuration))
    }

    private var reportsAsked: [Asked] {
        RecordingProtocol.asked.withLock { $0 }.filter { $0.url.host == YouTubeWatchReport.host }
    }

    @Test("Beginning asks for the player answer, then for its playback address with the cookies alone")
    func beginning() async throws {
        try RecordingProtocol.reset(player: WatchReportFixture.player())
        let client = try await self.makeClient()

        let report = try #require(try await client.beginWatchReport(videoId: WatchReportFixture.videoId))

        let asked = RecordingProtocol.asked.withLock { $0 }
        #expect(asked.map(\.method) == ["POST", "GET"])
        #expect(asked.first?.url.path.hasSuffix("/youtubei/v1/player") == true)
        let playback = try #require(self.reportsAsked.first)
        #expect(playback.url.path == YouTubeWatchReport.playbackPath)
        #expect(playback.cookie?.contains("__Secure-3PAPISID=mock-token") == true)
        #expect(playback.authorization == nil)
        let parameters = WatchReportFixture.parameters(of: playback.url)
        #expect(parameters["cpn"] == [report.playbackNonce])
        #expect(parameters["cmt"] == ["0"])
        #expect(parameters["docid"] == [WatchReportFixture.videoId])
    }

    @Test("Finishing asks for the watch-time address with the seconds watched")
    func finishing() async throws {
        try RecordingProtocol.reset(player: WatchReportFixture.player())
        let client = try await self.makeClient()
        let report = try #require(try await client.beginWatchReport(videoId: WatchReportFixture.videoId))

        try await client.finishWatchReport(report, seconds: 30)

        let watchtime = try #require(self.reportsAsked.last)
        #expect(self.reportsAsked.count == 2)
        #expect(watchtime.url.path == YouTubeWatchReport.watchtimePath)
        #expect(watchtime.cookie?.contains("__Secure-3PAPISID=mock-token") == true)
        #expect(WatchReportFixture.parameters(of: watchtime.url)["et"] == ["30.000"])
    }

    @Test("A brand account reports nothing and asks for nothing")
    func brandAccount() async throws {
        try RecordingProtocol.reset(player: WatchReportFixture.player())
        let client = try await self.makeClient()
        client.brandIdProvider = { "mock-brand" }

        let report = try await client.beginWatchReport(videoId: WatchReportFixture.videoId)

        #expect(report == nil)
        #expect(RecordingProtocol.asked.withLock { $0 }.isEmpty)
    }

    @Test("The cookies go nowhere when the answer's address is somewhere else")
    func strayAddress() async throws {
        let player = WatchReportFixture.player(playback: "https://example.com/api/stats/playback?\(WatchReportFixture.query)")
        try RecordingProtocol.reset(player: player)
        let client = try await self.makeClient()

        let report = try await client.beginWatchReport(videoId: WatchReportFixture.videoId)

        #expect(report == nil)
        #expect(RecordingProtocol.asked.withLock { $0 }.map(\.method) == ["POST"])
    }

    @Test("A refused report throws, 401 and 403 as an expired sign-in", arguments: [(403, true), (401, true), (500, false)])
    func refusedReport(status: Int, isAuthError: Bool) async throws {
        try RecordingProtocol.reset(player: WatchReportFixture.player(), reportStatus: status)
        let client = try await self.makeClient()

        do {
            _ = try await client.beginWatchReport(videoId: WatchReportFixture.videoId)
            Issue.record("A refused report did not throw")
        } catch let error as YTMusicError {
            if case .authExpired = error {
                #expect(isAuthError)
            } else {
                #expect(!isAuthError)
            }
        }
    }

    @Test("A report answered with a redirect goes no further: the cookies stay where they were sent")
    func redirectedReport() async throws {
        try RecordingProtocol.reset(player: WatchReportFixture.player(), reportStatus: 302)
        let client = try await self.makeClient()

        await #expect(throws: (any Error).self) {
            _ = try await client.beginWatchReport(videoId: WatchReportFixture.videoId)
        }

        let hosts = RecordingProtocol.asked.withLock { $0 }.map(\.url.host)
        #expect(hosts == ["www.youtube.com", YouTubeWatchReport.host])
    }

    @Test("What was begun for one account is not finished for another")
    func accountChanged() async throws {
        try RecordingProtocol.reset(player: WatchReportFixture.player())
        let client = try await self.makeClient()
        let begun = try #require(try await client.beginWatchReport(videoId: WatchReportFixture.videoId))
        let stale = try #require(YouTubeWatchReport(
            player: WatchReportFixture.player(),
            videoId: WatchReportFixture.videoId,
            accountGeneration: begun.accountGeneration &+ 1
        ))

        await #expect(throws: CancellationError.self) {
            try await client.finishWatchReport(stale, seconds: 10)
        }
        #expect(self.reportsAsked.count == 1)
    }
}
