import Testing
@testable import Specto

/// YouTube full view's key and pointer rules (ADR-0066).
@Suite("YouTube full view", .tags(.service))
struct YouTubeFullViewTests {
    @Test("Escape leaves full view, unless a text field has it")
    func escapeLeavesFullView() {
        #expect(YouTubeFullView.exitsFullView(keyCode: 53, isEditingText: false))
        #expect(!YouTubeFullView.exitsFullView(keyCode: 53, isEditingText: true))
        // F, space and the arrows belong to the player.
        #expect(!YouTubeFullView.exitsFullView(keyCode: 3, isEditingText: false))
        #expect(!YouTubeFullView.exitsFullView(keyCode: 49, isEditingText: false))
    }

    @Test("The toolbar comes down at the top edge and stays while the pointer is near it")
    func toolbarRevealFollowsPointer() {
        // Hidden: only the very top, or the menu bar above the window, shows it.
        #expect(YouTubeFullView.revealsToolbar(distanceFromTop: 0, isRevealed: false))
        #expect(YouTubeFullView.revealsToolbar(distanceFromTop: -20, isRevealed: false))
        #expect(!YouTubeFullView.revealsToolbar(distanceFromTop: 40, isRevealed: false))

        // Shown: it stays while the pointer moves to the tabs, then hides.
        #expect(YouTubeFullView.revealsToolbar(distanceFromTop: 40, isRevealed: true))
        #expect(YouTubeFullView.revealsToolbar(distanceFromTop: 90, isRevealed: true))
        #expect(!YouTubeFullView.revealsToolbar(distanceFromTop: 120, isRevealed: true))
    }

    @Test("The toolbar hides only in full view while the video plays")
    func toolbarHidesWhilePlaying() {
        #expect(YouTubeFullView.hidesToolbar(isActive: true, isRevealed: false, isVideoPlaying: true))
        // Paused, it stays, like the player bar.
        #expect(!YouTubeFullView.hidesToolbar(isActive: true, isRevealed: false, isVideoPlaying: false))
        // The pointer at the top brings it down.
        #expect(!YouTubeFullView.hidesToolbar(isActive: true, isRevealed: true, isVideoPlaying: true))
        // Outside full view (any other page, or a window that isn't full screen) it shows.
        #expect(!YouTubeFullView.hidesToolbar(isActive: false, isRevealed: false, isVideoPlaying: true))
    }

    @Test("A full screen transition that never finishes goes by the window after a few seconds")
    func stalledTransitionSettles() {
        // The animation takes under a second: full view waits for it.
        #expect(!YouTubeFullView.settlesTransition(after: .milliseconds(800)))
        #expect(!YouTubeFullView.settlesTransition(after: .seconds(2)))
        // A failed entry sends no did-enter notification.
        #expect(YouTubeFullView.settlesTransition(after: .seconds(4)))
    }
}
