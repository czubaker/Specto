import Foundation
import Testing
@testable import Specto

@Suite("YouTube home pagination")
@MainActor
struct YouTubeHomePaginationTests {
    @Test("YouTubeHomeViewModel advances cursor generation, preserves videos on stalled cursor, and stops on cycles")
    func filteredContinuationPagesAndStalledCursor() async {
        let mockClient = MockYouTubeClient()
        let initialVideo = MockYouTubeClient.makeVideo(videoId: "existing-0")
        mockClient.homeFeed = YouTubeFeed(videos: [initialVideo], continuation: "c1")
        mockClient.homeContinuationPages = [
            YouTubeFeed(videos: [initialVideo], continuation: "c2"),
            YouTubeFeed(videos: [initialVideo], continuation: "c3"),
            YouTubeFeed(videos: [initialVideo], continuation: "c4"),
            YouTubeFeed(videos: [initialVideo], continuation: "c5"),
            YouTubeFeed(videos: [initialVideo], continuation: "c6"),
            YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "fresh-6")], continuation: "c7"),
            YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "fresh-7")], continuation: "c7"),
        ]

        let viewModel = YouTubeHomeViewModel(client: mockClient)
        await viewModel.load()
        let initialCursorGen = viewModel.paginationCursorGeneration

        await viewModel.loadMore()
        #expect(viewModel.videos.map(\.videoId) == ["existing-0"])
        #expect(viewModel.hasMoreVideos == true)
        #expect(viewModel.paginationCursorGeneration == initialCursorGen + 1)

        await viewModel.loadMore()
        #expect(viewModel.videos.map(\.videoId) == ["existing-0", "fresh-6"])
        #expect(viewModel.hasMoreVideos == true)

        await viewModel.loadMore()
        #expect(viewModel.videos.map(\.videoId) == ["existing-0", "fresh-6", "fresh-7"])
        #expect(viewModel.hasMoreVideos == false)

        let cyclicClient = MockYouTubeClient()
        cyclicClient.homeFeed = YouTubeFeed(videos: [initialVideo], continuation: "cycle-a")
        cyclicClient.homeContinuationPages = [
            YouTubeFeed(videos: [initialVideo], continuation: "cycle-b"),
            YouTubeFeed(videos: [initialVideo], continuation: "cycle-a"),
        ]
        let cyclicViewModel = YouTubeHomeViewModel(client: cyclicClient)
        await cyclicViewModel.load()
        await cyclicViewModel.loadMore()
        #expect(cyclicViewModel.hasMoreVideos == false)
    }
}
