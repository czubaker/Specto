import XCTest

/// UI tests for the ExploreView.
@MainActor
final class ExploreViewUITests: SpectoUITestCase {
    // MARK: - Basic Display

    func testExploreViewDisplaysTitle() {
        launchDefault()

        navigateToExplore()

        XCTAssertTrue(self.waitForPage(titled: "Explore"), "Explore title should be visible")
    }

    func testExploreViewShowsContent() {
        launchWithMockHome() // Explore uses same mock data format

        navigateToExplore()

        let scrollView = app.scrollViews["exploreView.scrollView"].firstMatch
        XCTAssertTrue(waitForElement(scrollView, timeout: 10))
    }

    func testExploreViewIsScrollable() {
        launchWithMockHome(sectionCount: 5)

        navigateToExplore()

        let scrollView = app.scrollViews["exploreView.scrollView"].firstMatch
        XCTAssertTrue(waitForElement(scrollView))

        scrollView.swipeUp()
        scrollView.swipeDown()
    }

    // MARK: - Navigation

    func testExploreNavigationFromTabBar() {
        launchDefault()

        navigateToExplore()

        XCTAssertTrue(self.waitForPage(titled: "Explore"))
    }

    // MARK: - Player Bar Integration

    func testExploreViewShowsPlayerBar() {
        launchWithMockPlayer(isPlaying: true)

        navigateToExplore()

        let playPauseButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Play' OR label CONTAINS 'Pause'")
        ).firstMatch
        XCTAssertTrue(waitForElement(playPauseButton, timeout: 10))
    }
}
