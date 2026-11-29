import Foundation
import Testing
@testable import Specto

// MARK: - YouTubeShortParsingTests

@Suite("Short watch page parsing", .tags(.parser))
struct YouTubeShortParsingTests {
    /// The watch page (`next`) of one of Google for Developers' Shorts,
    /// captured with `api-explorer --youtube --guest` (November 2026) and cut
    /// to the primary and secondary info; tracking params are dropped and
    /// redirect tokens read `REDACTED`.
    private func loadFixture(_ name: String) throws -> [String: Any] {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json"))
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try #require(object as? [String: Any])
    }

    @Test("A Short's watch page names its channel, avatar and subscription like any video's")
    func parsesShortWatchPage() throws {
        let data = try WatchNextParser.parse(self.loadFixture("youtube_watch_next_short"))
        let channel = try #require(data.channel)

        #expect(channel.channelId == "UC_x5XG1OV2P6uZZ5FSM9Ttw")
        #expect(channel.name == "Google for Developers")
        #expect(channel.thumbnailURL != nil)
        #expect(channel.subscriberCountText == "2.69M subscribers")
        #expect(data.isSubscribed == false)
        #expect(data.viewCountText?.isEmpty == false)
    }
}

// MARK: - YouTubeShortsDetailsTests

@Suite(.serialized)
@MainActor
struct YouTubeShortsDetailsTests {
    @Test("A short's details come from its watch page once and seed its channel's subscription")
    func loadsShortDetails() async throws {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        let short = YouTubeVideo(videoId: "short-1", title: "Short", viewCountText: "1K views", isShort: true)
        client.shorts = [short]
        client.watchNextDataByVideoId = ["short-1": WatchNextData(
            videoTitle: "Short", viewCountText: "1,024 views", publishedText: "2 days ago",
            channel: YouTubeChannel(channelId: "UCshorts", name: "Shorts Channel", thumbnailURL: URL(string: "https://example.com/a.jpg")),
            related: [], isSubscribed: true
        )]
        let model = YouTubeShortsViewModel(client: client)
        await model.load()
        #expect(model.channel(for: short) == nil)

        let details = try #require(await model.loadDetails(for: "short-1"))
        #expect(details.channel?.name == "Shorts Channel")
        #expect(model.channel(for: short)?.channelId == "UCshorts")
        #expect(subscriptions.isSubscribed(to: "UCshorts") == true)

        // Cached: no second request, and the user's own change stands.
        await subscriptions.setSubscribed(false, channelId: "UCshorts", client: client)
        await model.loadDetails(for: "short-1")
        #expect(client.requestedWatchNextVideoIds == ["short-1"])
        #expect(subscriptions.isSubscribed(to: "UCshorts") == false)
    }

    @Test("Refreshing the feed forgets the loaded details")
    func refreshForgetsDetails() async {
        let client = MockYouTubeClient()
        let short = YouTubeVideo(videoId: "short-2", title: "Short", isShort: true)
        client.shorts = [short]
        client.watchNextDataByVideoId = ["short-2": WatchNextData(
            videoTitle: "Short", viewCountText: nil, publishedText: nil,
            channel: YouTubeChannel(channelId: "UCshorts2", name: "Channel"), related: []
        )]
        let model = YouTubeShortsViewModel(client: client)
        await model.load()
        await model.loadDetails(for: "short-2")
        #expect(model.channel(for: short) != nil)

        await model.refresh()
        #expect(model.channel(for: short) == nil)
    }
}
