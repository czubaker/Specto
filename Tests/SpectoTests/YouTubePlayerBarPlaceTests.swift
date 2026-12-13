import Testing
@testable import Specto

/// Where the iPhone and iPad app puts a video that plays away from its page (ADR-0078).
@Suite("YouTube player bar place", .serialized)
@MainActor
struct YouTubePlayerBarPlaceTests {
    @Test(
        "Only an iPad window of regular width has the player bar",
        arguments: [
            (isPad: true, isRegularWidth: true, hasPlayerBar: true),
            (isPad: true, isRegularWidth: false, hasPlayerBar: false),
            (isPad: false, isRegularWidth: true, hasPlayerBar: false),
            (isPad: false, isRegularWidth: false, hasPlayerBar: false),
        ]
    )
    func hasPlayerBar(isPad: Bool, isRegularWidth: Bool, hasPlayerBar: Bool) {
        #expect(YouTubePlayerBarPlace.hasPlayerBar(isPad: isPad, isRegularWidth: isRegularWidth) == hasPlayerBar)
    }

    @Test(
        "A video put away goes where the window has room for it",
        arguments: [
            (isPad: true, isRegularWidth: true, location: YouTubePlayerService.SurfaceLocation.playerBar),
            (isPad: true, isRegularWidth: false, location: .floating),
            (isPad: false, isRegularWidth: true, location: .floating),
            (isPad: false, isRegularWidth: false, location: .floating),
        ]
    )
    func putAwayFromPage(isPad: Bool, isRegularWidth: Bool, location: YouTubePlayerService.SurfaceLocation) {
        let player = Self.makePlayer()
        player.dockInline()
        let hasPlayerBar = YouTubePlayerBarPlace.hasPlayerBar(isPad: isPad, isRegularWidth: isRegularWidth)

        player.putAwayFromPage(hasPlayerBar: hasPlayerBar)

        #expect(player.surfaceLocation == location)
        #expect(player.isAwayFromPage)
    }

    @Test("The bar's slot waits under the page only where a video put away comes into it")
    func slotWaitsWhereTheVideoGoes() {
        let withBar = YouTubePlayerBarPlace.leaveBehavior(hasPlayerBar: true)
        let withoutBar = YouTubePlayerBarPlace.leaveBehavior(hasPlayerBar: false)

        #expect(withBar == .shrinkIntoPlayerBar)
        #expect(withoutBar == .popOutToWindow)
        #expect(YouTubePlayerBarSurfaceSlot.isShown(
            isDetachedWindow: false,
            hasCurrentVideo: true,
            surfaceLocation: .inline,
            leaveBehavior: withBar
        ))
    }

    @Test(
        "A video away from its page follows the window when it gains or loses the bar",
        arguments: [
            // Narrowed: from the bar into the mini player.
            (from: YouTubePlayerService.SurfaceLocation.playerBar, hasPlayerBar: false, to: YouTubePlayerService.SurfaceLocation.floating),
            // Widened: from the mini player into the bar.
            (from: .floating, hasPlayerBar: true, to: .playerBar),
            // Already where it belongs.
            (from: .playerBar, hasPlayerBar: true, to: .playerBar),
            (from: .floating, hasPlayerBar: false, to: .floating),
            // On its page, it stays there.
            (from: .inline, hasPlayerBar: false, to: .inline),
            (from: .inline, hasPlayerBar: true, to: .inline),
        ]
    )
    func followsTheWindow(
        from: YouTubePlayerService.SurfaceLocation,
        hasPlayerBar: Bool,
        to: YouTubePlayerService.SurfaceLocation
    ) {
        let player = Self.makePlayer()
        switch from {
        case .playerBar: player.dockInPlayerBar()
        case .floating: player.popOutToWindow()
        default: player.dockInline()
        }
        #expect(player.surfaceLocation == from)

        player.followPlayerBarPlace(hasPlayerBar: hasPlayerBar)

        #expect(player.surfaceLocation == to)
    }

    @Test("Nothing playing moves nowhere")
    func nothingPlayingStays() {
        #expect(YouTubePlayerBarPlace.relocation(of: .none, hasPlayerBar: true) == nil)
        #expect(YouTubePlayerBarPlace.relocation(of: .none, hasPlayerBar: false) == nil)
    }

    private static func makePlayer() -> YouTubePlayerService {
        let player = YouTubePlayerService(
            playbackController: MockYouTubeWatchPlaybackController(),
            leaveVideoBehavior: { .popOutToWindow }
        )
        player.play(video: MockYouTubeClient.makeVideo(videoId: "video-a"))
        return player
    }
}
