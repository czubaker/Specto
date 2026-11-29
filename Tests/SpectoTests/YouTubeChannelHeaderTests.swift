import Foundation
import Testing
@testable import Specto

// MARK: - Fixtures

/// Captured with `api-explorer --youtube --guest` (November 2026): the
/// Google for Developers channel page and its About panel (`browse` with the
/// header's continuation). Tracking params are dropped and redirect tokens
/// read `REDACTED`.
private func loadFixture(_ name: String) throws -> [String: Any] {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json"))
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    return try #require(object as? [String: Any])
}

// MARK: - YouTubeChannelHeaderParserTests

@Suite("Channel header parsing", .tags(.parser))
struct YouTubeChannelHeaderParserTests {
    @Test("The header gives the banner, verified mark, metadata line, preview, first link and About token")
    func parsesHeader() throws {
        let detail = try #require(ChannelPageParser.parse(loadFixture("youtube_channel"), channelId: "UC_x5XG1OV2P6uZZ5FSM9Ttw"))
        let header = detail.header

        #expect(header.bannerURL?.absoluteString.contains("w2120") == true)
        #expect(header.verification == .verified)
        #expect(header.metadataParts == ["@GoogleDevelopers", "2.65M subscribers", "6K videos"])
        #expect(header.descriptionPreview?.hasPrefix("Subscribe to join a community") == true)
        #expect(header.descriptionMoreText == "...more")
        #expect(header.aboutContinuation?.isEmpty == false)
        #expect(header.moreLinksText == "and 7 more links")

        // The link opens its destination, not YouTube's redirect page.
        let link = try #require(header.primaryLink)
        #expect(link.title == "TikTok")
        #expect(link.url.host() == "www.tiktok.com")
        #expect(link.url.path() == "/@googlefordevs")
    }

    @Test("A page without a header view model parses with an empty header")
    func emptyHeader() {
        let header = ChannelPageParser.header(of: ["header": ["c4TabbedHeaderRenderer": [:]]])
        #expect(header == YouTubeChannelHeader())
    }

    @Test("An official artist channel gets the note, not the check")
    func artistBadge() {
        let data: [String: Any] = ["header": ["pageHeaderRenderer": ["content": ["pageHeaderViewModel": [
            "title": ["dynamicTextViewModel": ["text": [
                "content": "Artist",
                "attachmentRuns": [["element": ["type": ["imageType": ["image": ["sources": [
                    ["clientResource": ["imageName": "AUDIO_BADGE"]],
                ]]]]]]],
            ]]],
        ]]]]]
        #expect(ChannelPageParser.header(of: data).verification == .artist)
    }

    @Test("Links keep only web destinations; YouTube's own links stay as they are")
    func destinationURLs() {
        let redirect: [String: Any] = ["urlEndpoint": [
            "url": "https://www.youtube.com/redirect?event=channel_header&redir_token=REDACTED&q=https%3A%2F%2Fexample.com%2Fpage",
        ]]
        #expect(ChannelPageParser.destinationURL(of: redirect)?.absoluteString == "https://example.com/page")

        let direct: [String: Any] = ["urlEndpoint": ["url": "https://www.youtube.com/@channel/community"]]
        #expect(ChannelPageParser.destinationURL(of: direct)?.path() == "/@channel/community")

        let script: [String: Any] = ["urlEndpoint": [
            "url": "https://www.youtube.com/redirect?q=javascript%3Aalert(1)",
        ]]
        #expect(ChannelPageParser.destinationURL(of: script) == nil)
    }

    @Test("The About panel gives the whole description, every link and the stats")
    func parsesAbout() throws {
        let about = try #require(ChannelPageParser.about(loadFixture("youtube_channel_about")))

        #expect(about.description?.hasPrefix("Welcome to Google for Developers!") == true)
        #expect(about.links.count == 7)
        let first = try #require(about.links.first)
        #expect(first.title == "LinkedIn")
        #expect(first.displayURL == "linkedin.com/showcase/googledevelopers")
        #expect(first.url.absoluteString == "https://www.linkedin.com/showcase/googledevelopers/")
        #expect(about.stats.contains("Joined Aug 22, 2007"))
        #expect(about.stats.contains("United States"))
        #expect(about.stats.first == "2.69M subscribers")
        #expect(about.channelURL == "www.youtube.com/@GoogleDevelopers")
        #expect(about.linksLabel == "Links")
        #expect(about.descriptionLabel == "Description")
        #expect(ChannelPageParser.about(["onResponseReceivedEndpoints": []]) == nil)
    }
}

// MARK: - YouTubeChannelHeaderViewModelTests

@Suite(.serialized)
@MainActor
struct YouTubeChannelHeaderViewModelTests {
    private static let channelId = "UCheader"

    private static func preference(current: String) -> ChannelNotificationPreference {
        ChannelNotificationPreference(channelId: self.channelId, options: [
            .init(level: .all, label: "All", params: "mock-all", isCurrent: current == "mock-all"),
            .init(level: .personalized, label: "Personalized", params: "mock-personalized", isCurrent: current == "mock-personalized"),
            .init(level: .none, label: "None", params: "mock-none", isCurrent: current == "mock-none"),
        ])
    }

    private static func watchNext(channelId: String, isSubscribed: Bool, preference: ChannelNotificationPreference? = nil) -> WatchNextData {
        WatchNextData(
            videoTitle: "Video", viewCountText: nil, publishedText: nil,
            channel: YouTubeChannel(channelId: channelId, name: "Channel"), related: [],
            isSubscribed: isSubscribed, notificationPreference: preference
        )
    }

    private static func detail(videos: [YouTubeVideo], tabs: [YouTubeChannelTab] = []) -> YouTubeChannelDetail {
        YouTubeChannelDetail(
            channel: YouTubeChannel(channelId: self.channelId, name: "Channel"),
            videos: videos,
            tabs: tabs,
            header: YouTubeChannelHeader(aboutContinuation: "mock-about")
        )
    }

    @Test("The subscription and bell come from one of the channel's own videos, skipping others' videos")
    func readsSubscriptionFromOwnVideo() async {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        client.channelDetail = Self.detail(videos: [
            YouTubeVideo(videoId: "featured", title: "Featured", channelId: nil),
            YouTubeVideo(videoId: "own", title: "Own", channelId: Self.channelId),
        ])
        client.watchNextDataByVideoId = [
            "featured": Self.watchNext(channelId: "UCsomeoneElse", isSubscribed: false),
            "own": Self.watchNext(channelId: Self.channelId, isSubscribed: true, preference: Self.preference(current: "mock-personalized")),
        ]
        let model = YouTubeChannelViewModel(channelId: Self.channelId, client: client)
        await model.load()
        #expect(model.isSubscribed == nil)

        await model.loadSubscription()

        #expect(client.requestedWatchNextVideoIds == ["featured", "own"])
        #expect(model.isSubscribed == true)
        #expect(subscriptions.isSubscribed(to: Self.channelId) == true)
        #expect(model.notificationPreference?.current?.params == "mock-personalized")
    }

    @Test("Unsubscribing hides the bell; subscribing again shows the bell YouTube set once it is read")
    func subscribeCycle() async {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        client.channelDetail = Self.detail(videos: [YouTubeVideo(videoId: "own", title: "Own")])
        client.watchNextDataByVideoId = [
            "own": Self.watchNext(channelId: Self.channelId, isSubscribed: true, preference: Self.preference(current: "mock-all")),
        ]
        let model = YouTubeChannelViewModel(channelId: Self.channelId, client: client)
        await model.load()
        await model.loadSubscription()
        #expect(model.notificationPreference?.currentLevel == .all)

        await model.setSubscribed(false)
        #expect(model.isSubscribed == false)
        #expect(model.notificationPreference == nil)
        #expect(client.subscriptionChanges.last?.subscribed == false)

        await model.setSubscribed(true)
        // The bell read before the change no longer applies.
        #expect(model.isSubscribed == true)
        #expect(model.notificationPreference == nil)

        client.watchNextDataByVideoId["own"] = Self.watchNext(
            channelId: Self.channelId, isSubscribed: true, preference: Self.preference(current: "mock-personalized")
        )
        await model.loadSubscription()
        #expect(model.notificationPreference?.currentLevel == .personalized)
        #expect(client.subscriptionChanges.map(\.subscribed) == [false, true])
    }

    @Test("Picking a bell option shows at once; a refusal rolls it back")
    func picksBellOption() async throws {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        client.channelDetail = Self.detail(videos: [YouTubeVideo(videoId: "own", title: "Own")])
        let preference = Self.preference(current: "mock-personalized")
        client.watchNextDataByVideoId = ["own": Self.watchNext(channelId: Self.channelId, isSubscribed: true, preference: preference)]
        let model = YouTubeChannelViewModel(channelId: Self.channelId, client: client)
        await model.load()
        await model.loadSubscription()

        for option in preference.options {
            await model.setNotificationPreference(option)
            #expect(model.notificationPreference?.current?.params == option.params)
        }
        #expect(client.notificationPreferenceChanges == ["mock-all", "mock-personalized", "mock-none"])

        client.error = URLError(.notConnectedToInternet)
        let all = try #require(preference.options.first)
        await model.setNotificationPreference(all)
        #expect(model.notificationPreference?.current?.params == "mock-none")
    }

    @Test("A channel with no landing videos reads its subscription from its Videos tab, keeping that page")
    func fallsBackToVideosTab() async {
        let subscriptions = YouTubeChannelSubscriptions.shared
        subscriptions.reset()
        defer { subscriptions.reset() }

        let client = MockYouTubeClient()
        let videosTab = YouTubeChannelTab(kind: .videos, title: "Videos", params: "mock-videos")
        client.channelDetail = Self.detail(videos: [], tabs: [videosTab])
        client.channelTabPages = ["mock-videos": YouTubeChannelTabPage(videos: [YouTubeVideo(videoId: "tabbed", title: "Tabbed")])]
        client.watchNextDataByVideoId = ["tabbed": Self.watchNext(channelId: Self.channelId, isSubscribed: false)]
        let model = YouTubeChannelViewModel(channelId: Self.channelId, client: client)
        await model.load()

        await model.loadSubscription()

        #expect(model.isSubscribed == false)
        #expect(model.page(for: videosTab)?.videos.map(\.videoId) == ["tabbed"])
    }

    @Test("The About panel loads once, from the header's token")
    func loadsAboutOnce() async {
        let client = MockYouTubeClient()
        client.channelDetail = Self.detail(videos: [])
        client.channelAbout = YouTubeChannelAbout(description: "About text", stats: ["Joined 2007"])
        let model = YouTubeChannelViewModel(channelId: Self.channelId, client: client)
        await model.load()

        await model.loadAbout()
        await model.loadAbout()

        #expect(model.about?.description == "About text")
        #expect(client.channelAboutRequests == ["mock-about"])
    }
}
