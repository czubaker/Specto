import Foundation
import Testing
@testable import Specto

/// The Guest's YouTube Home (ADR-0071): Continue Watching, then New From
/// Subscriptions, then YouTube's public rails.
@Suite("YouTubeHomeViewModel Guest feeds", .serialized, .tags(.viewModel), .timeLimit(.minutes(1)))
@MainActor
struct YouTubeHomeGuestFeedsTests {
    let mockClient: MockYouTubeClient
    let sut: YouTubeHomeViewModel

    init() {
        self.mockClient = MockYouTubeClient()
        self.mockClient.homeFeed = .empty
        self.mockClient.homeChips = []
        self.mockClient.homeShelves = []
        self.mockClient.destinationFeed = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "public")],
            continuation: nil
        )
        self.mockClient.historyFeed = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "resume", watchedPercent: 40)],
            continuation: nil
        )
        self.sut = YouTubeHomeViewModel(client: self.mockClient)
    }

    private var subscriptionsRail: YouTubeHomeSection {
        YouTubeHomeSection(
            id: YouTubeClient.guestSubscriptionsRailID,
            title: "New From Subscriptions",
            videos: [MockYouTubeClient.makeVideo(videoId: "new-upload")],
            kind: .shelf
        )
    }

    private static let publicRailIDs = ["guest-news", "guest-sports", "guest-gaming", "guest-learning"]

    private func waitForRail() async {
        for _ in 0 ..< 1000 where !self.sut.sections.contains(where: { $0.id == YouTubeClient.guestSubscriptionsRailID }) {
            await Task.yield()
        }
    }

    @Test("The Guest's own rails come first, then the public rails")
    func guestRailsThenPublicRails() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()
        await self.waitForRail()

        #expect(self.sut.loadingState == .loaded)
        #expect(self.sut.sections.map(\.id) == ["continue-watching", YouTubeClient.guestSubscriptionsRailID] + Self.publicRailIDs)
        #expect(self.mockClient.guestSubscriptionsRailRequests == [false])
    }

    @Test("A rail that lands after the public rails takes its place after Continue Watching")
    func lateRailSlotsInAfterContinueWatching() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail
        self.mockClient.holdsGuestSubscriptionsRail = true

        await self.sut.load()
        #expect(self.sut.sections.map(\.id) == ["continue-watching"] + Self.publicRailIDs)

        self.mockClient.releaseGuestSubscriptionsRail()
        await self.waitForRail()

        #expect(self.sut.sections.map(\.id) == ["continue-watching", YouTubeClient.guestSubscriptionsRailID] + Self.publicRailIDs)
    }

    @Test("Without Continue Watching the rail leads, and public rails still follow")
    func railWithoutContinueWatching() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.historyFeed = .empty
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()
        await self.waitForRail()

        #expect(self.sut.sections.map(\.id) == [YouTubeClient.guestSubscriptionsRailID] + Self.publicRailIDs)
    }

    @Test("Refresh asks for fresh feeds")
    func refreshForcesFeeds() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()
        await self.waitForRail()
        await self.sut.refresh()
        await self.waitForRail()

        #expect(self.mockClient.guestSubscriptionsRailRequests == [false, true])
        #expect(self.sut.sections.filter { $0.id == YouTubeClient.guestSubscriptionsRailID }.count == 1)
    }

    @Test("A Google account's Home neither asks for the rail nor adds public rails to its own")
    func accountHomeUnchanged() async {
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()

        #expect(self.mockClient.guestSubscriptionsRailRequests.isEmpty)
        #expect(self.sut.sections.map(\.id) == ["continue-watching"])
        #expect(self.mockClient.destinationFeedCallCount == 0)
    }
}
