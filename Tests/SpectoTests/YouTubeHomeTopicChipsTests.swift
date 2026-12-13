import Foundation
import Testing
@testable import Specto

// MARK: - YouTubeHomeTopicChipsTests

/// The topics a Home feed offers, as the iPhone's category buttons name them.
@Suite("YouTubeHomeViewModel topic chips", .serialized, .tags(.viewModel), .timeLimit(.minutes(1)))
@MainActor
struct YouTubeHomeTopicChipsTests {
    let mockClient: MockYouTubeClient
    let sut: YouTubeHomeViewModel

    init() {
        self.mockClient = MockYouTubeClient()
        self.sut = YouTubeHomeViewModel(client: self.mockClient)
    }

    @Test("The feed's topics are named whether their rails are loaded or not, up to the rail cap")
    func topicChipsNameEveryOfferedTopic() async {
        self.mockClient.homeFeed = YouTubeFeed(
            videos: MockYouTubeClient.makeVideos(count: 3),
            continuation: nil
        )
        self.mockClient.homeChips = (0 ..< 10).map { index in
            YouTubeHomeChip(title: "Topic \(index)", continuation: "tok-\(index)")
        }
        self.mockClient.homeTopicFeeds = Dictionary(uniqueKeysWithValues: (0 ..< 10).map { index in
            ("tok-\(index)", YouTubeFeed(videos: MockYouTubeClient.makeVideos(count: 2), continuation: nil))
        })
        #expect(self.sut.topicChips.isEmpty)

        await self.sut.load()

        // Two rails are loaded; the buttons on the phone name all eight.
        #expect(self.sut.topicChips.map(\.title) == (0 ..< 8).map { "Topic \($0)" })
        #expect(self.sut.topicChips.map(\.continuation) == (0 ..< 8).map { "tok-\($0)" })
        #expect(self.mockClient.requestedTopicContinuations.count == 2)

        // A new feed brings its own topics, with its own tokens.
        self.mockClient.homeChips = [YouTubeHomeChip(title: "Music", continuation: "tok-music")]
        self.mockClient.homeTopicFeeds = [
            "tok-music": YouTubeFeed(videos: MockYouTubeClient.makeVideos(count: 2), continuation: nil),
        ]
        await self.sut.refresh()

        #expect(self.sut.topicChips.map(\.continuation) == ["tok-music"])
    }
}
