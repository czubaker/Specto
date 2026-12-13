import Testing
@testable import Specto

/// Where the iPhone and iPad app puts a video that plays away from its page (ADR-0078).
@Suite("YouTube player bar place")
@MainActor
struct YouTubePlayerBarPlaceTests {
    typealias Location = YouTubePlayerService.SurfaceLocation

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
            (isPad: true, isRegularWidth: true, location: Location.playerBar),
            (isPad: true, isRegularWidth: false, location: .floating),
            (isPad: false, isRegularWidth: true, location: .floating),
            (isPad: false, isRegularWidth: false, location: .floating),
        ]
    )
    func awayLocation(isPad: Bool, isRegularWidth: Bool, location: Location) {
        let hasPlayerBar = YouTubePlayerBarPlace.hasPlayerBar(isPad: isPad, isRegularWidth: isRegularWidth)
        #expect(YouTubePlayerBarPlace.awayLocation(hasPlayerBar: hasPlayerBar) == location)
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
            (from: Location.playerBar, hasPlayerBar: false, to: Location?.some(.floating)),
            // Widened: from the mini player into the bar.
            (from: .floating, hasPlayerBar: true, to: .playerBar),
            // Already where it belongs.
            (from: .playerBar, hasPlayerBar: true, to: nil),
            (from: .floating, hasPlayerBar: false, to: nil),
            // On its page, or with nothing playing, it stays.
            (from: .inline, hasPlayerBar: false, to: nil),
            (from: .inline, hasPlayerBar: true, to: nil),
            (from: .none, hasPlayerBar: false, to: nil),
            (from: .none, hasPlayerBar: true, to: nil),
        ]
    )
    func followsTheWindow(from: Location, hasPlayerBar: Bool, to: Location?) {
        #expect(YouTubePlayerBarPlace.relocation(of: from, hasPlayerBar: hasPlayerBar) == to)
    }
}
