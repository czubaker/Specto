import Foundation
import Testing
@testable import Specto

/// The notification bell beside Subscribe on the watch page.
@Suite("YouTube watch page bell", .serialized, .tags(.viewModel))
@MainActor
struct YouTubeWatchBellTests {
    private static let channelId = "UCwatchbell"

    private static func preference(current: String) -> ChannelNotificationPreference {
        ChannelNotificationPreference(channelId: self.channelId, options: [
            .init(level: .all, label: "All", params: "mock-all", isCurrent: current == "mock-all"),
            .init(level: .personalized, label: "Personalized", params: "mock-personalized", isCurrent: current == "mock-personalized"),
            .init(level: .none, label: "None", params: "mock-none", isCurrent: current == "mock-none"),
        ])
    }

    private static func watchNext(isSubscribed: Bool, preference: ChannelNotificationPreference? = nil) -> WatchNextData {
        WatchNextData(
            videoTitle: "Video", viewCountText: nil, publishedText: nil,
            channel: YouTubeChannel(channelId: self.channelId, name: "Channel"), related: [],
            isSubscribed: isSubscribed, notificationPreference: preference
        )
    }

    @Test("Subscribing on the page brings the bell in once it's read again")
    func bellAfterSubscribing() async {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        client.watchNextData = Self.watchNext(isSubscribed: false)
        let model = YouTubeWatchViewModel(video: MockYouTubeClient.makeVideo(videoId: "bell"), client: client)
        await model.load()
        #expect(model.notificationPreference == nil)

        // YouTube now has the channel followed, at its default level.
        client.watchNextData = Self.watchNext(isSubscribed: true, preference: Self.preference(current: "mock-personalized"))
        await model.toggleSubscribed()
        #expect(model.isSubscribed)
        #expect(model.notificationPreference == nil, "The bell loaded with the page belongs to the old subscription")

        await model.reloadNotificationPreference()
        #expect(model.notificationPreference?.current?.params == "mock-personalized")
    }

    @Test("A read that doesn't show the subscription yet is tried again")
    func bellAfterStaleRead() async {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        client.watchNextData = Self.watchNext(isSubscribed: false)
        let model = YouTubeWatchViewModel(video: MockYouTubeClient.makeVideo(videoId: "bell"), client: client)
        model.bellReadRetryDelay = .zero
        await model.load()
        await model.toggleSubscribed()
        let reads = client.getWatchNextCallCount

        // The first read after subscribing still shows the old state.
        let fresh = Self.watchNext(isSubscribed: true, preference: Self.preference(current: "mock-personalized"))
        client.beforeWatchNextReturnByCallCount = { callCount in
            guard callCount == reads + 2 else { return }
            await MainActor.run { client.watchNextData = fresh }
        }
        await model.reloadNotificationPreference()

        #expect(client.getWatchNextCallCount == reads + 2)
        #expect(model.isSubscribed)
        #expect(model.notificationPreference?.current?.params == "mock-personalized")
    }

    @Test("Already subscribed, the page shows the bell it loaded and reads nothing more")
    func bellWhenAlreadySubscribed() async {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        client.watchNextData = Self.watchNext(isSubscribed: true, preference: Self.preference(current: "mock-all"))
        let model = YouTubeWatchViewModel(video: MockYouTubeClient.makeVideo(videoId: "bell"), client: client)
        await model.load()
        let reads = client.getWatchNextCallCount

        await model.reloadNotificationPreference()

        #expect(model.notificationPreference?.current?.params == "mock-all")
        #expect(client.getWatchNextCallCount == reads)
    }
}
