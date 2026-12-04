import Foundation
import Testing
@testable import Specto

/// The Guest's YouTube watches are recorded once a video plays, with where it
/// stopped, and playback resumes there (ADR-0069).
@Suite(.serialized, .tags(.service))
@MainActor
struct GuestWatchRecorderTests {
    private struct Fixture {
        let player: YouTubePlayerService
        let library: GuestLibrary
        let recorder: GuestWatchRecorder
    }

    private func makeFixture(signedIn: Bool = false) async -> Fixture {
        let authService = AuthService(webKitManager: MockWebKitManager())
        if signedIn {
            authService.completeLogin(sapisid: "REDACTED")
        } else {
            await authService.checkLoginStatus()
        }
        let player = YouTubePlayerService(
            playbackController: MockYouTubeWatchPlaybackController(),
            shouldPopOutOnNavigateAway: { false }
        )
        let library = GuestLibrary(store: GuestLibraryStore(directory: nil))
        let recorder = GuestWatchRecorder(
            player: player,
            authService: authService,
            library: library,
            sampleInterval: .milliseconds(20)
        )
        recorder.start()
        return Fixture(player: player, library: library, recorder: recorder)
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0 ..< 200 {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// What the watch page reports once the video's media is ready.
    private func ready(
        _ videoId: String,
        isPlaying: Bool = true,
        progress: Double,
        duration: Double = 600,
        isAd: Bool = false
    ) -> YouTubePlayerService.PlaybackUpdate {
        .init(
            isPlaying: isPlaying,
            progress: progress,
            duration: duration,
            hasReadyMedia: true,
            videoId: videoId,
            boundVideoId: videoId,
            isAd: isAd
        )
    }

    /// Lets pending observation callbacks run.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(100))
    }

    @Test("A watch is recorded once the video plays, with where it stopped")
    func recordsWatchAndPosition() async {
        let fixture = await self.makeFixture()
        let player = fixture.player
        let library = fixture.library

        player.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        await self.settle()
        #expect(library.watchEntries.isEmpty)
        #expect(library.videoHint(videoId: "abc")?.title == "Test Video")

        player.updatePlaybackState(self.ready("abc", progress: 0))
        #expect(await self.waitUntil { library.watchEntries.count == 1 })

        player.updatePlaybackState(self.ready("abc", progress: 120))
        #expect(await self.waitUntil { library.watchEntries.first?.position == 120 })

        player.updatePlaybackState(self.ready("abc", isPlaying: false, progress: 130))
        #expect(await self.waitUntil { library.watchEntries.first?.position == 130 })
        #expect(library.watchEntries.map(\.video.videoId) == ["abc"])
        #expect(library.watchedPercent(videoId: "abc") == 22)
    }

    @Test("A video opened from a link gets its real title and channel in History")
    func linkVideoGetsRealMetadata() async {
        let fixture = await self.makeFixture()
        let player = fixture.player
        let library = fixture.library
        player.play(video: YouTubeVideo(videoId: "abc", title: YouTubePlayerService.linkPlaceholderTitle))
        player.updatePlaybackState(self.ready("abc", progress: 0))
        #expect(await self.waitUntil { library.watchEntries.count == 1 })
        #expect(library.watchEntries.first?.video.isPlaceholder == true)

        // The watch page loads, then gives the player its title.
        library.rememberVideo(YouTubeVideo(videoId: "abc", title: "Real", channelName: "Page Channel"))
        player.adoptLoadedTitle("Real", videoId: "abc")

        #expect(await self.waitUntil { library.watchEntries.first?.video.channelName == "Page Channel" })
        #expect(library.watchEntries.first?.video.title == "Real")
    }

    @Test("What a card showed wins over the player's copy of the video")
    func cardMetadataWins() async {
        let fixture = await self.makeFixture()
        let library = fixture.library
        library.rememberVideo(MockYouTubeClient.makeVideo(videoId: "abc", title: "From Card", channelName: "Card Channel"))
        fixture.player.play(video: YouTubeVideo(videoId: "abc", title: "Player Copy", channelName: "Previous Channel"))
        fixture.player.updatePlaybackState(self.ready("abc", progress: 0))

        #expect(await self.waitUntil { library.watchEntries.count == 1 })
        #expect(library.watchEntries.first?.video.title == "From Card")
        #expect(library.watchEntries.first?.video.channelName == "Card Channel")
        #expect(library.videoHint(videoId: "abc")?.channelName == "Card Channel")
    }

    @Test("An ad doesn't count as a watch")
    func adIsNotAWatch() async {
        let fixture = await self.makeFixture()
        fixture.player.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        fixture.player.updatePlaybackState(self.ready("abc", progress: 3, duration: 15, isAd: true))
        await self.settle()

        #expect(fixture.library.watchEntries.isEmpty)
    }

    @Test("Nothing is recorded for a Google account")
    func skipsGoogleAccounts() async {
        let fixture = await self.makeFixture(signedIn: true)
        fixture.player.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        fixture.player.updatePlaybackState(self.ready("abc", progress: 0))
        await self.settle()

        #expect(fixture.library.watchEntries.isEmpty)
        #expect(fixture.library.videoHint(videoId: "abc") == nil)
    }

    @Test("Nothing is sampled while the next video loads, so its resume point stays")
    func waitsForTheVideoToLoad() async {
        let fixture = await self.makeFixture()
        let player = fixture.player
        let library = fixture.library
        player.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        player.updatePlaybackState(self.ready("abc", progress: 200))
        #expect(await self.waitUntil { library.watchEntries.first?.position == 200 })

        // Played again: until the page reports its media, the player's
        // progress is 0 and not where the video is.
        player.play(video: MockYouTubeClient.makeVideo(videoId: "abc"), forceReload: true)
        player.updatePlaybackState(.init(isPlaying: true, progress: 0, duration: 0, videoId: "abc"))
        await self.settle()
        #expect(library.watchEntries.first?.position == 200)

        player.updatePlaybackState(self.ready("abc", progress: 201))
        #expect(await self.waitUntil { library.watchEntries.first?.position == 201 })
    }

    @Test("A page that moved on to another video shows that video's like")
    func driftShowsTheNewVideosState() {
        let player = YouTubePlayerService(
            playbackController: MockYouTubeWatchPlaybackController(),
            shouldPopOutOnNavigateAway: { false }
        )
        let client = MockYouTubeClient()
        client.guestVideoStates["a"] = GuestVideoState(rating: .like, isInWatchLater: true, resumePosition: nil)
        client.guestVideoStates["b"] = GuestVideoState(rating: .dislike, isInWatchLater: false, resumePosition: nil)
        player.youtubeClient = client
        player.play(video: MockYouTubeClient.makeVideo(videoId: "a"))
        #expect(player.currentRating == .like)

        player.updatePlaybackState(self.ready("b", progress: 1))

        #expect(player.currentVideo?.videoId == "b")
        #expect(player.currentRating == .dislike)
        #expect(!player.isInWatchLater)
    }

    @Test("Signing in with a video open stops showing the Guest's like and Watch Later")
    func identitySwitchDropsGuestState() {
        let player = YouTubePlayerService(
            playbackController: MockYouTubeWatchPlaybackController(),
            shouldPopOutOnNavigateAway: { false }
        )
        let client = MockYouTubeClient()
        client.guestVideoStates["abc"] = GuestVideoState(rating: .like, isInWatchLater: true, resumePosition: nil)
        player.youtubeClient = client
        player.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        #expect(player.currentRating == .like)

        // A Google account has no Guest state.
        client.guestVideoStates = [:]
        player.reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: false)

        #expect(player.currentRating == .none)
        #expect(!player.isInWatchLater)
    }

    @Test("A video the Guest left partway resumes there, with its like and Watch Later shown")
    func playerResumesFromGuestLibrary() {
        let controller = MockYouTubeWatchPlaybackController()
        let player = YouTubePlayerService(playbackController: controller, shouldPopOutOnNavigateAway: { false })
        let client = MockYouTubeClient()
        client.guestVideoStates["abc"] = GuestVideoState(rating: .like, isInWatchLater: true, resumePosition: 200)
        player.youtubeClient = client

        player.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        #expect(controller.reloadResumeSeconds == [200])
        #expect(player.currentRating == .like)
        #expect(player.isInWatchLater)

        // An explicit start, such as a timestamp link, wins.
        player.play(video: MockYouTubeClient.makeVideo(videoId: "other"))
        client.guestVideoStates["linked"] = GuestVideoState(rating: .none, isInWatchLater: false, resumePosition: 300)
        player.play(video: MockYouTubeClient.makeVideo(videoId: "linked"), startAt: 42)
        #expect(controller.reloadResumeSeconds.last == 42)
    }

    @Test("A queued video the Guest left partway resumes there too")
    func queuedVideoResumesFromGuestLibrary() {
        let controller = MockYouTubeWatchPlaybackController()
        let player = YouTubePlayerService(playbackController: controller, shouldPopOutOnNavigateAway: { false })
        let client = MockYouTubeClient()
        client.guestVideoStates["queued"] = GuestVideoState(rating: .none, isInWatchLater: false, resumePosition: 120)
        player.youtubeClient = client
        player.play(video: MockYouTubeClient.makeVideo(videoId: "first"))
        player.addToQueue(MockYouTubeClient.makeVideo(videoId: "fresh"))
        player.addToQueue(MockYouTubeClient.makeVideo(videoId: "queued"))

        #expect(player.advanceToQueuedVideo())
        #expect(controller.loadedVideoIds.last == "fresh")

        player.playFromQueue(at: 0)
        #expect(controller.reloadedVideoIds.last == "queued")
        #expect(controller.reloadResumeSeconds.last == 120)
    }
}
