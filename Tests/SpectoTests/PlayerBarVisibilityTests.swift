import Foundation
import Testing
@testable import Specto

// MARK: - PlayerBarVisibilityTests

@MainActor
@Suite(.serialized, .tags(.model))
struct PlayerBarVisibilityTests {
    private static let song = Song(
        id: "test-song",
        title: "Test Song",
        artists: [Artist(id: "UC_TEST", name: "Test Artist")],
        album: nil,
        duration: 180,
        thumbnailURL: nil,
        videoId: "test-video"
    )

    private static let video = YouTubeVideo(videoId: "test-video", title: "Test Video")

    // MARK: - Policy

    @Test("The music bar shows once a track or a queue is loaded, not while the mini player is on screen")
    func musicPolicy() {
        #expect(!PlayerBarVisibility.showsMusicBar(hasCurrentTrack: false, hasQueue: false, isMiniPlayerOnScreen: false))
        #expect(PlayerBarVisibility.showsMusicBar(hasCurrentTrack: true, hasQueue: false, isMiniPlayerOnScreen: false))
        #expect(PlayerBarVisibility.showsMusicBar(hasCurrentTrack: false, hasQueue: true, isMiniPlayerOnScreen: false))
        #expect(!PlayerBarVisibility.showsMusicBar(hasCurrentTrack: true, hasQueue: true, isMiniPlayerOnScreen: true))
    }

    @Test("The YouTube bar shows once a video or a queue is loaded, not while the pop-out is on screen")
    func youtubePolicy() {
        #expect(!PlayerBarVisibility.showsYouTubeBar(hasCurrentVideo: false, hasQueue: false, isPoppedOutOnScreen: false))
        #expect(PlayerBarVisibility.showsYouTubeBar(hasCurrentVideo: true, hasQueue: false, isPoppedOutOnScreen: false))
        #expect(PlayerBarVisibility.showsYouTubeBar(hasCurrentVideo: false, hasQueue: true, isPoppedOutOnScreen: false))
        #expect(!PlayerBarVisibility.showsYouTubeBar(hasCurrentVideo: true, hasQueue: true, isPoppedOutOnScreen: true))
    }

    // MARK: - Music

    @Test("The music bar follows the player: empty, playing, mini player, mini player in the Dock")
    func musicPlayerState() {
        let player = PlayerService()
        #expect(!player.showsMainWindowPlayerBar)

        player.currentTrack = Self.song
        #expect(player.showsMainWindowPlayerBar)

        player.isMiniPlayerVisible = true
        #expect(!player.showsMainWindowPlayerBar)

        player.isMiniPlayerMiniaturized = true
        #expect(player.showsMainWindowPlayerBar)

        player.isMiniPlayerVisible = false
        player.isMiniPlayerMiniaturized = false
        // The music video window has no controls of its own.
        player.showVideo = true
        #expect(player.showsMainWindowPlayerBar)
    }

    // MARK: - YouTube

    @Test("The YouTube bar follows the player: empty, queued, playing, popped out, pop-out in the Dock, docked")
    func youtubePlayerState() {
        let player = YouTubePlayerService(playbackController: MockYouTubeWatchPlaybackController())
        #expect(!player.showsMainWindowPlayerBar)

        player.addToQueue(Self.video)
        #expect(player.showsMainWindowPlayerBar)
        player.clearQueue()
        #expect(!player.showsMainWindowPlayerBar)

        player.play(video: Self.video)
        #expect(player.surfaceLocation == .inline)
        #expect(player.showsMainWindowPlayerBar)

        player.popOutToWindow()
        #expect(!player.showsMainWindowPlayerBar)

        player.isFloatingWindowMiniaturized = true
        #expect(player.showsMainWindowPlayerBar)
        player.isFloatingWindowMiniaturized = false

        player.dockInline()
        #expect(player.showsMainWindowPlayerBar)

        player.stop()
        #expect(!player.showsMainWindowPlayerBar)
    }
}
