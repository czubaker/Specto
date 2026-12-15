import Foundation
import Testing
@testable import Specto

// MARK: - HomeLayoutTests

/// Home's parts as the Mac, the iPad and the iPhone draw them (ADR-0081).
@Suite("Home layout", .tags(.model))
struct HomeLayoutTests {
    @Test("Home comes as Continue Watching, the category buttons, then the recommendations")
    func standardHome() {
        #expect(HomePart.standardOrder == [.continueWatching, .categories, .recommendations])
        let layout = HomeLayout(parts: HomePart.standardOrder, categoriesAsButtons: true, hasPickedCategory: false)
        #expect(layout.blocks == [.continueWatching, .categoryButtons, .recommendations])
    }

    @Test("A picked category takes the recommendations' place; what is above the buttons, and the buttons, stay")
    func pickedCategoryReplacesWhatIsBelow() {
        let picked = HomeLayout(parts: HomePart.standardOrder, categoriesAsButtons: true, hasPickedCategory: true)
        #expect(picked.blocks == [.continueWatching, .categoryButtons, .pickedCategory])

        // Whatever follows the recommendations gives way too.
        let feedFirst = HomeLayout(
            parts: [.categories, .recommendations, .continueWatching],
            categoriesAsButtons: true,
            hasPickedCategory: true
        )
        #expect(feedFirst.blocks == [.categoryButtons, .pickedCategory])
    }

    @Test("The buttons sit right above the recommendations wherever Categories is in the order")
    func buttonsBelongToTheRecommendations() {
        // The order the iPhone and iPad had before 1.10.0, kept by anyone who stored it.
        let categoriesFirst = HomeLayout(
            parts: [.categories, .continueWatching, .recommendations],
            categoriesAsButtons: true,
            hasPickedCategory: false
        )
        #expect(categoriesFirst.blocks == [.continueWatching, .categoryButtons, .recommendations])

        let categoriesLast = HomeLayout(
            parts: [.recommendations, .continueWatching, .categories],
            categoriesAsButtons: true,
            hasPickedCategory: false
        )
        #expect(categoriesLast.blocks == [.categoryButtons, .recommendations, .continueWatching])
    }

    @Test("As rows, the categories are where Settings puts them, as Home was before")
    func rowsKeepTheirPlace() {
        let rows = HomeLayout(parts: HomePart.standardOrder, categoriesAsButtons: false, hasPickedCategory: false)
        #expect(rows.blocks == [.continueWatching, .categoryRows, .recommendations])
        // A stale pick means nothing without buttons.
        let stale = HomeLayout(parts: HomePart.standardOrder, categoriesAsButtons: false, hasPickedCategory: true)
        #expect(stale.blocks == rows.blocks)
    }

    @Test("Buttons need both the categories and a feed to go back to; without either they are rows or nothing")
    func buttonsNeedBothParts() {
        #expect(!HomeLayout.offersButtons(parts: [.continueWatching, .categories]))
        #expect(!HomeLayout.offersButtons(parts: [.continueWatching, .recommendations]))

        let noFeed = HomeLayout(parts: [.continueWatching, .categories], categoriesAsButtons: true, hasPickedCategory: false)
        #expect(noFeed.blocks == [.continueWatching, .categoryRows])

        let noCategories = HomeLayout(parts: [.continueWatching, .recommendations], categoriesAsButtons: true, hasPickedCategory: false)
        #expect(noCategories.blocks == [.continueWatching, .recommendations])
    }

    @Test("The categories are the feed's rails, then the topics whose rails aren't loaded, never Continue Watching")
    func categoriesOfAFeed() {
        let sections = [
            YouTubeHomeSection(id: "continue", title: "Continue Watching", videos: [], kind: .continueWatching),
            YouTubeHomeSection(id: "topic-News", title: "News", videos: [], kind: .topic),
        ]
        let topics = [
            YouTubeHomeChip(title: "News", continuation: "tok-news"),
            YouTubeHomeChip(title: "Music", continuation: "tok-music"),
        ]
        let categories = HomeCategory.all(sections: sections, topics: topics)
        #expect(categories.map(\.id) == ["topic-News", "topic-Music"])
        // A loaded rail needs no request; a topic's button asks when picked.
        #expect(categories.map(\.continuation) == [nil, "tok-music"])
    }

    @Test("Continue Watching is pulled up to the buttons only where it is right above them")
    func railAboveButtons() {
        let standard = HomeLayout(parts: HomePart.standardOrder, categoriesAsButtons: true, hasPickedCategory: false)
        #expect(standard.hasRailAboveButtons)
        let rows = HomeLayout(parts: HomePart.standardOrder, categoriesAsButtons: false, hasPickedCategory: false)
        #expect(!rows.hasRailAboveButtons)
        let railLast = HomeLayout(
            parts: [.categories, .recommendations, .continueWatching],
            categoriesAsButtons: true,
            hasPickedCategory: false
        )
        #expect(!railLast.hasRailAboveButtons)
    }

    @Test("The rail gives up its spacing beyond the gap, the descent, and the room of details its cards lack")
    func railPullUp() {
        let channelOnly = [YouTubeVideo(videoId: "a", title: "A", channelName: "Channel")]
        let withViews = [
            YouTubeVideo(videoId: "a", title: "A", channelName: "Channel"),
            YouTubeVideo(videoId: "b", title: "B", channelName: "Channel", viewCountText: "1K views"),
        ]
        let spacing = HomeLayout.categoryButtonsGap + 10
        #expect(HomeLayout.pullUpOfRailAboveButtons(videos: channelOnly, stackSpacing: spacing, emptyLine: 16, descent: 3) == 29)
        #expect(HomeLayout.pullUpOfRailAboveButtons(videos: withViews, stackSpacing: spacing, emptyLine: 16, descent: 3) == 13)
        // A stack tighter than the gap is not pushed apart.
        #expect(HomeLayout.pullUpOfRailAboveButtons(
            videos: withViews,
            stackSpacing: HomeLayout.categoryButtonsGap - 4,
            emptyLine: 16,
            descent: 3
        ) == 3)
    }
}

// MARK: - HomeCategoryButtonsLoadingTests

/// What Home asks YouTube for while its categories are buttons.
@Suite("Home category buttons loading", .serialized, .tags(.viewModel), .timeLimit(.minutes(1)))
@MainActor
struct HomeCategoryButtonsLoadingTests {
    private func makeClient() -> MockYouTubeClient {
        let client = MockYouTubeClient()
        client.homeFeed = YouTubeFeed(videos: MockYouTubeClient.makeVideos(count: 3), continuation: nil)
        client.homeChips = (0 ..< 8).map { YouTubeHomeChip(title: "Topic \($0)", continuation: "tok-\($0)") }
        client.homeTopicFeeds = Dictionary(uniqueKeysWithValues: (0 ..< 8).map { index in
            ("tok-\(index)", YouTubeFeed(videos: MockYouTubeClient.makeVideos(count: 2), continuation: nil))
        })
        return client
    }

    @Test("With buttons, a load asks for no topic's videos; a picked category asks for its own, once")
    func buttonsLoadTopicsOnDemand() async {
        let client = self.makeClient()
        let sut = YouTubeHomeViewModel(client: client, loadsTopicRailsUpFront: { false })

        await sut.load()

        #expect(client.requestedTopicContinuations.isEmpty)
        #expect(sut.loadingState == .loaded)
        #expect(sut.videos.count == 3)
        // Every topic is still offered by name, and waits for rows to be turned on.
        #expect(sut.topicChips.count == 8)
        #expect(sut.hasMoreTopicRails)

        let categories = HomeCategory.all(sections: sut.sections, topics: sut.topicChips)
        let topics = HomeTopics()
        await topics.load(categories[2], client: client)
        await topics.load(categories[2], client: client)

        #expect(client.requestedTopicContinuations == ["tok-2"])
        #expect(topics.videos[categories[2].id]?.count == 2)
        #expect(topics.state(for: categories[2]) == .loaded)

        // A new feed's topics have tokens of their own.
        topics.reset()
        #expect(topics.videos.isEmpty)
        #expect(topics.state(for: categories[2]) == .idle)
    }

    @Test("With rows, a load still asks for the first two topics' rails")
    func rowsLoadTheFirstTopics() async {
        let client = self.makeClient()
        let sut = YouTubeHomeViewModel(client: client, loadsTopicRailsUpFront: { true })

        await sut.load()

        #expect(Set(client.requestedTopicContinuations) == ["tok-0", "tok-1"])
    }

    @Test("Rows turned on after a load with buttons ask for the topics that waited")
    func rowsTurnedOnLaterLoadTheQueue() async {
        let client = self.makeClient()
        let sut = YouTubeHomeViewModel(client: client, loadsTopicRailsUpFront: { false })
        await sut.load()

        await sut.loadMoreTopicRails()

        #expect(!client.requestedTopicContinuations.isEmpty)
        #expect(sut.sections.contains { $0.kind == .topic })
    }
}

// MARK: - MacHomeSettingsTests

@Suite("Mac Home settings", .serialized, .tags(.model))
@MainActor
struct MacHomeSettingsTests {
    @Test("Nothing stored is the standard Home with buttons; what Settings changes is kept")
    func storesItsChoices() throws {
        let suite = "MacHomeSettingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let fresh = MacHomeSettings(defaults: defaults)
        #expect(fresh.partNames == ["continueWatching", "categories", "recommendations"])
        #expect(fresh.hiddenPartNames.isEmpty)
        #expect(fresh.categoriesAsButtons)

        fresh.partNames = ["recommendations", "categories", "continueWatching"]
        fresh.hiddenPartNames = ["continueWatching"]
        fresh.categoriesAsButtons = false

        let again = MacHomeSettings(defaults: defaults)
        #expect(again.partNames == ["recommendations", "categories", "continueWatching"])
        #expect(again.hiddenPartNames == ["continueWatching"])
        #expect(!again.categoriesAsButtons)
    }
}

// MARK: - YouTubeGridZoomPinchTests

@Suite("Grid zoom pinch", .tags(.model))
@MainActor
struct YouTubeGridZoomPinchTests {
    @Test("A pinch steps once for each quarter the fingers spread or close, from the last step")
    func stepsByQuarters() {
        var steps = YouTubeGridZoomPinchSteps()
        #expect(steps.step(magnification: 1.1) == nil)
        #expect(steps.step(magnification: 1.25) == .zoomIn)
        // The next step is a quarter beyond the last one, not beyond the start.
        #expect(steps.step(magnification: 1.4) == nil)
        #expect(steps.step(magnification: 1.6) == .zoomIn)
        // Closing the fingers again steps back.
        #expect(steps.step(magnification: 1.3) == nil)
        #expect(steps.step(magnification: 1.25) == .zoomOut)
    }

    @Test("A pinch that ends, or is cancelled, leaves nothing for the next one")
    func endForgetsThePinch() {
        var steps = YouTubeGridZoomPinchSteps()
        #expect(steps.step(magnification: 0.7) == .zoomOut)
        steps.end()
        #expect(steps == YouTubeGridZoomPinchSteps())
        #expect(steps.step(magnification: 0.9) == nil)
        #expect(steps.step(magnification: 0) == nil)
    }

    @Test("A tap during a pinch, or just after it, is the pinch's own; a later one is a tap")
    func tapsAroundAPinch() {
        var time = ContinuousClock.now
        let taps = YouTubeGridZoomPinchTaps(now: { time })
        #expect(!taps.swallowsTap)

        // Started, whether or not it has stepped the zoom.
        taps.pinchChanged()
        #expect(taps.swallowsTap)

        taps.pinchEnded()
        time += .milliseconds(200)
        #expect(taps.swallowsTap)

        time += .milliseconds(200)
        #expect(!taps.swallowsTap)

        // An end without a pinch (the gesture state settling) starts no wait.
        taps.pinchEnded()
        #expect(!taps.swallowsTap)
    }
}
