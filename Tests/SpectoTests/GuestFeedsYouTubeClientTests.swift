import Foundation
import Testing
@testable import Specto

/// The Guest's feeds through `YouTubeClient` (ADR-0071): Subscriptions, the
/// inbox, and the Home rail, built from channels' public uploads feeds that
/// go out without cookies.
@Suite(.serialized, .tags(.api))
@MainActor
struct GuestFeedsYouTubeClientTests {
    static let channelA = "UC" + String(repeating: "a", count: 22)
    static let channelB = "UC" + String(repeating: "b", count: 22)

    /// Serves an uploads feed per channel and records what was asked.
    private final class FeedServer: @unchecked Sendable {
        private let lock = NSLock()
        private var feeds: [String: Data] = [:]
        private var requests: [URLRequest] = []
        private var holds = false
        private let gate = DispatchSemaphore(value: 0)

        func setFeed(_ data: Data?, for channelId: String) {
            self.lock.withLock { self.feeds[channelId] = data }
        }

        /// Holds feed requests until `release()`, five seconds at most.
        func hold() {
            self.lock.withLock { self.holds = true }
        }

        func release() {
            self.lock.withLock { self.holds = false }
            // One for each request that may be waiting.
            self.gate.signal()
            self.gate.signal()
        }

        var seen: [URLRequest] {
            self.lock.withLock { self.requests }
        }

        func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
            guard let url = request.url else { throw URLError(.badURL) }
            let channelId = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "channel_id" }?.value
            let shouldHold = self.lock.withLock { () -> Bool in
                self.requests.append(request)
                return self.holds
            }
            if shouldHold {
                _ = self.gate.wait(timeout: .now() + 5)
            }
            let body = self.lock.withLock { () -> Data? in
                guard url.path == "/feeds/videos.xml", let channelId else { return nil }
                return self.feeds[channelId]
            }
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: body == nil ? 404 : 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/xml"]
            ) else { throw URLError(.badURL) }
            return (response, body ?? Data())
        }
    }

    private struct Harness {
        let client: YouTubeClient
        let library: GuestLibrary
        let session: URLSession
        let server: FeedServer
    }

    private func makeGuestHarness() async -> Harness {
        let webKitManager = WebKitManager.makeTestInstance()
        let authService = AuthService(webKitManager: webKitManager)
        await authService.checkLoginStatus()
        let session = MockURLProtocol.makeMockSession()
        let server = FeedServer()
        MockURLProtocol.setRequestHandler(for: session) { request in
            try server.respond(to: request)
        }
        let library = GuestLibrary(store: GuestLibraryStore(directory: nil))
        let client = YouTubeClient(
            authService: authService,
            webKitManager: webKitManager,
            session: session,
            cache: APICache(),
            guestLibrary: library
        )
        return Harness(client: client, library: library, session: session, server: server)
    }

    private static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// An upload in a test feed: its video, how long ago it went up, and
    /// whether it's a Short.
    private struct Entry {
        let id: String
        let age: TimeInterval
        var isShort = false
    }

    /// A feed for `channelId` with `entries`.
    private static func feed(channelId: String, name: String, entries: [Entry]) -> Data {
        let now = Date()
        let body = entries.map { entry in
            let id = entry.id
            let isShort = entry.isShort
            let age = entry.age
            return """
             <entry>
              <yt:videoId>\(id)</yt:videoId>
              <yt:channelId>\(channelId)</yt:channelId>
              <title>Title \(id)</title>
              <link rel="alternate" href="https://www.youtube.com/\(isShort ? "shorts/\(id)" : "watch?v=\(id)")"/>
              <author><name>\(name)</name><uri>https://www.youtube.com/channel/\(channelId)</uri></author>
              <published>\(Self.iso(now.addingTimeInterval(-age)))</published>
             </entry>
            """
        }.joined(separator: "\n")
        return Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
         <title>\(name)</title>
        \(body)
        </feed>
        """.utf8)
    }

    private func subscribe(_ harness: Harness, _ channelId: String, name: String) {
        harness.library.subscribe(channel: YouTubeChannel(channelId: channelId, name: name))
    }

    @Test("Subscriptions shows the channels' uploads, newest first, from cookieless feed requests")
    func subscriptionsFeedFromUploads() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        self.subscribe(harness, Self.channelA, name: "Channel A")
        self.subscribe(harness, Self.channelB, name: "Channel B")
        harness.server.setFeed(
            Self.feed(channelId: Self.channelA, name: "Channel A", entries: [
                Entry(id: "vidAAAlong1", age: 3600), Entry(id: "vidAAAshrt2", age: 7200, isShort: true),
            ]),
            for: Self.channelA
        )
        harness.server.setFeed(
            Self.feed(channelId: Self.channelB, name: "Channel B", entries: [Entry(id: "vidBBBlong1", age: 60)]),
            for: Self.channelB
        )

        let feed = try await harness.client.getSubscriptionsFeed()

        #expect(feed.videos.map(\.videoId) == ["vidBBBlong1", "vidAAAlong1"])
        #expect(feed.shorts.map(\.videoId) == ["vidAAAshrt2"])
        #expect(feed.continuation == nil)
        #expect(feed.videos.first?.channelName == "Channel B")
        #expect(feed.videos.allSatisfy { $0.publishedText?.isEmpty == false })
        let requests = harness.server.seen
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.url?.host == "www.youtube.com" && $0.url?.path == "/feeds/videos.xml" })
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil })
        #expect(harness.client.channelFeedSession.configuration.httpCookieStorage == nil)
        #expect(harness.client.channelFeedSession.configuration.httpShouldSetCookies == false)

        // Within half an hour the feeds aren't asked again.
        _ = try await harness.client.getSubscriptionsFeed()
        #expect(harness.server.seen.count == 2)
    }

    @Test("A channel the Guest leaves while the feeds load drops out of them")
    func unsubscribeWhileLoading() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        self.subscribe(harness, Self.channelA, name: "Channel A")
        self.subscribe(harness, Self.channelB, name: "Channel B")
        harness.server.setFeed(
            Self.feed(channelId: Self.channelA, name: "Channel A", entries: [Entry(id: "vidAAAlong1", age: 3600)]),
            for: Self.channelA
        )
        harness.server.setFeed(
            Self.feed(channelId: Self.channelB, name: "Channel B", entries: [Entry(id: "vidBBBlong1", age: 60)]),
            for: Self.channelB
        )
        harness.server.hold()

        let load = Task { try await harness.client.getSubscriptionsFeed() }
        for _ in 0 ..< 500 where harness.server.seen.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.library.unsubscribe(channelId: Self.channelB))
        harness.server.release()

        let feed = try await load.value
        #expect(feed.videos.map(\.videoId) == ["vidAAAlong1"])
    }

    @Test("Subscriptions shows the error when no channel's feed loads")
    func subscriptionsFeedFailure() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        self.subscribe(harness, Self.channelA, name: "Channel A")

        await #expect(throws: YTMusicError.self) {
            try await harness.client.getSubscriptionsFeed()
        }
    }

    @Test("The inbox lists the last seven days of uploads")
    func notificationsFromRecentUploads() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        self.subscribe(harness, Self.channelA, name: "Channel A")
        harness.server.setFeed(
            Self.feed(channelId: Self.channelA, name: "Channel A", entries: [
                Entry(id: "vidAAAnew01", age: 3600),
                Entry(id: "vidAAAshrt2", age: 2 * 86400, isShort: true),
                Entry(id: "vidAAAold03", age: 8 * 86400),
            ]),
            for: Self.channelA
        )

        let notifications = try await harness.client.getNotifications()

        #expect(notifications.map(\.id) == ["guest-upload-vidAAAnew01", "guest-upload-vidAAAshrt2"])
        #expect(notifications.allSatisfy { !$0.isRead })
        let first = try #require(notifications.first)
        #expect(first.message.contains("Channel A"))
        #expect(first.message.contains("Title vidAAAnew01"))
        #expect(first.video.videoId == "vidAAAnew01")
        #expect(first.sentTimeText?.isEmpty == false)
        #expect(notifications[1].video.isShort)
    }

    @Test("Home's rail holds the newest videos without Shorts, and nothing without subscriptions")
    func homeRail() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }

        #expect(await harness.client.getGuestSubscriptionsRail(forceRefresh: false) == nil)
        #expect(harness.server.seen.isEmpty)

        self.subscribe(harness, Self.channelA, name: "Channel A")
        let entries = (0 ..< 25).map { index in
            Entry(id: String(format: "vidAAA%05d", index), age: TimeInterval(index * 60), isShort: index == 0)
        }
        harness.server.setFeed(Self.feed(channelId: Self.channelA, name: "Channel A", entries: entries), for: Self.channelA)

        let rail = try #require(await harness.client.getGuestSubscriptionsRail(forceRefresh: false))

        #expect(rail.id == YouTubeClient.guestSubscriptionsRailID)
        #expect(rail.kind == .shelf)
        #expect(rail.videos.count == YouTubeClient.guestSubscriptionsRailCap)
        #expect(rail.videos.first?.videoId == "vidAAA00001")
        #expect(rail.videos.allSatisfy { !$0.isShort })

        // Forcing it asks the feeds again.
        _ = await harness.client.getGuestSubscriptionsRail(forceRefresh: true)
        #expect(harness.server.seen.count == 2)
    }

    @Test("Feeds show how much of each video the Guest watched")
    func watchedProgress() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        self.subscribe(harness, Self.channelA, name: "Channel A")
        harness.server.setFeed(
            Self.feed(channelId: Self.channelA, name: "Channel A", entries: [Entry(id: "vidAAAlong1", age: 60)]),
            for: Self.channelA
        )
        let watched = GuestVideo(YouTubeVideo(videoId: "vidAAAlong1", title: "Title vidAAAlong1", channelName: "Channel A"))
        harness.library.recordWatch(watched)
        harness.library.updateWatchPosition(videoId: "vidAAAlong1", position: 30, duration: 100)

        let feed = try await harness.client.getSubscriptionsFeed()

        #expect(feed.videos.first?.watchedPercent == 30)
    }
}
