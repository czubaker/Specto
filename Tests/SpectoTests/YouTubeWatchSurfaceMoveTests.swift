import CoreGraphics
import Testing
@testable import Specto

/// The video's move between the watch page and the player bar's slot (ADR-0073).
@Suite("YouTube watch surface move", .tags(.model))
@MainActor
struct YouTubeWatchSurfaceMoveTests {
    @Test("The move starts where the video was and ends on its new place")
    func framesRunFromStartToEnd() {
        let page = CGRect(x: 0, y: 52, width: 1100, height: 619)
        let slot = CGRect(x: 22, y: 706, width: 71, height: 40)

        #expect(YouTubeWatchSurfaceFlight.frame(from: page, to: slot, progress: 0) == page)
        #expect(YouTubeWatchSurfaceFlight.frame(from: page, to: slot, progress: 1) == slot)
        let middle = YouTubeWatchSurfaceFlight.frame(from: page, to: slot, progress: 0.5)
        #expect(middle == CGRect(x: 11, y: 379, width: 585.5, height: 329.5))
    }

    @Test("The move is quick at first and settles at the end")
    func easing() {
        #expect(YouTubeWatchSurfaceFlight.eased(0) == 0)
        #expect(YouTubeWatchSurfaceFlight.eased(1) == 1)
        #expect(YouTubeWatchSurfaceFlight.eased(0.5) > 0.5)
    }

    @Test("Only a move between the page and the bar is animated")
    func onlyBetweenPageAndBar() {
        #expect(YouTubeWatchContainerView.movesBetween(fromPlayerBarSlot: true, toPlayerBarSlot: false))
        #expect(YouTubeWatchContainerView.movesBetween(fromPlayerBarSlot: false, toPlayerBarSlot: true))
        // One bar's slot to the next page's, or one watch page to another: no move.
        #expect(!YouTubeWatchContainerView.movesBetween(fromPlayerBarSlot: true, toPlayerBarSlot: true))
        #expect(!YouTubeWatchContainerView.movesBetween(fromPlayerBarSlot: false, toPlayerBarSlot: false))
    }
}
