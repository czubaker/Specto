import XCTest

/// UI tests for the LibraryView.
@MainActor
final class LibraryViewUITests: SpectoUITestCase {
    // MARK: - Basic Display

    func testLibraryViewDisplaysTitle() {
        launchDefault()

        navigateToLibrary()

        // Verify Library title is displayed
        XCTAssertTrue(self.waitForPage(titled: "Library"), "Library title should be visible")
    }

    func testLibraryViewShowsLoadingState() {
        launchDefault()

        navigateToLibrary()

        // Should eventually show content or loading
        XCTAssertTrue(self.waitForPage(titled: "Library", timeout: 10))
    }

    // MARK: - Playlist Display

    func testLibraryViewWithMockPlaylists() {
        launchWithMockLibrary(playlistCount: 5)

        navigateToLibrary()

        // The view should show playlists
        let scrollView = app.scrollViews.firstMatch
        XCTAssertTrue(waitForElement(scrollView, timeout: 10))
    }

    func testLibraryViewIsScrollable() {
        launchWithMockLibrary(playlistCount: 20)

        navigateToLibrary()

        let scrollView = app.scrollViews.firstMatch
        XCTAssertTrue(waitForElement(scrollView))

        scrollView.swipeUp()
        scrollView.swipeDown()
    }

    // MARK: - Navigation Integration

    func testLibraryNavigationFromTabBar() {
        launchDefault()

        // Navigate to Library with its tab, by accessibility identifier
        navigateToLibrary()

        XCTAssertTrue(self.waitForPage(titled: "Library"))
    }

    // MARK: - Player Bar Integration

    func testLibraryViewShowsPlayerBar() {
        launchWithMockPlayer(isPlaying: true)

        navigateToLibrary()

        let playPauseButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Play' OR label CONTAINS 'Pause'")
        ).firstMatch
        XCTAssertTrue(waitForElement(playPauseButton, timeout: 10))
    }
}
