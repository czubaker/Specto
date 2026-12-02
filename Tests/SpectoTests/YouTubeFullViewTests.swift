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
}
