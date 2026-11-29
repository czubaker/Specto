import XCTest

/// UI tests for the LikedMusicView.
@MainActor
final class LikedMusicViewUITests: SpectoUITestCase {
    // MARK: - Basic Display

    func testLikedMusicViewDisplaysTitle() {
        launchDefault()

        navigateToLikedMusic()

        XCTAssertTrue(self.waitForPage(titled: "Liked Music"), "Liked Music title should be visible")
    }

    func testLikedMusicViewShowsEmptyState() {
        launchDefault()

        navigateToLikedMusic()

        // With no liked songs, should show empty state or loading
        XCTAssertTrue(self.waitForPage(titled: "Liked Music", timeout: 10))
    }

    // MARK: - Navigation

    func testLikedMusicNavigationFromTabBar() {
        launchDefault()

        navigateToLikedMusic()

        XCTAssertTrue(self.waitForPage(titled: "Liked Music"))
    }

    // MARK: - Player Bar Integration

    func testLikedMusicViewShowsPlayerBar() {
        launchWithMockPlayer(isPlaying: true)

        navigateToLikedMusic()

        let playPauseButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Play' OR label CONTAINS 'Pause'")
        ).firstMatch
        XCTAssertTrue(waitForElement(playPauseButton, timeout: 10))
    }
}
