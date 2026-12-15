import XCTest

/// UI tests for the section tabs in the middle of the main window's toolbar,
/// which replaced the sidebar (ADR-0052), and the toolbar's Search button.
@MainActor
final class TabBarUITests: SpectoUITestCase {
    // MARK: - Tabs in the Bar

    func testTabBarShowsDefaultMusicTabs() {
        self.launchDefault()

        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 15), "Home tab should exist")

        let defaultTabs = [
            TestAccessibilityID.TabBar.exploreTab,
            TestAccessibilityID.TabBar.chartsTab,
            TestAccessibilityID.TabBar.likedMusicTab,
            TestAccessibilityID.TabBar.libraryTab,
            TestAccessibilityID.TabBar.historyTab,
        ]
        for identifier in defaultTabs {
            XCTAssertTrue(self.app.buttons[identifier].firstMatch.exists, "\(identifier) should be a tab by default")
        }

        // Search has a toolbar button of its own rather than a tab.
        let searchButton = self.app.buttons[TestAccessibilityID.TabBar.searchButton].firstMatch
        XCTAssertTrue(searchButton.exists, "Search should be a toolbar button")

        // The standard tabs fit the narrowest window, so nothing goes into More.
        XCTAssertFalse(
            self.menuButton(TestAccessibilityID.TabBar.moreMenu).exists,
            "The standard tabs should fit without a More menu"
        )
    }

    func testOffByDefaultMusicTabsAreNotInTheBar() {
        self.launchDefault()

        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 15), "Home tab should exist")

        let offByDefault = [
            TestAccessibilityID.TabBar.moodsAndGenresTab,
            TestAccessibilityID.TabBar.newReleasesTab,
            TestAccessibilityID.TabBar.podcastsTab,
        ]
        for identifier in offByDefault {
            XCTAssertFalse(self.app.buttons[identifier].firstMatch.exists, "\(identifier) should be off the bar by default")
        }
    }

    // MARK: - Switching Pages

    func testNavigateToHome() {
        self.launchDefault()

        self.navigateToExplore()
        XCTAssertTrue(self.waitForPage(titled: "Explore"), "Explore should be on screen before going Home")

        self.navigateToHome()
        XCTAssertTrue(self.waitForPage(titled: "Home"), "The Home tab should show Home")
    }

    func testNavigateToExplore() {
        self.launchDefault()

        self.navigateToExplore()

        XCTAssertTrue(self.waitForPage(titled: "Explore"), "The Explore tab should show Explore")
    }

    func testNavigateToCharts() {
        self.launchDefault()

        self.navigateToTab(TestAccessibilityID.TabBar.chartsTab)

        XCTAssertTrue(self.waitForPage(titled: "Charts"), "The Charts tab should show Charts")
    }

    func testNavigateToLikedMusic() {
        self.launchDefault()

        self.navigateToLikedMusic()

        XCTAssertTrue(self.waitForPage(titled: "Liked Music"), "The Liked Music tab should show Liked Music")
    }

    func testNavigateToLibrary() {
        self.launchDefault()

        self.navigateToLibrary()

        XCTAssertTrue(self.waitForPage(titled: "Library"), "The Library tab should show Library")
    }

    func testNavigateToHistory() {
        self.launchDefault()

        self.navigateToTab(TestAccessibilityID.TabBar.historyTab)

        XCTAssertTrue(self.waitForPage(titled: "Listening History"), "The History tab should show Listening History")
    }

    func testSwitchingBetweenTabs() {
        self.launchDefault()

        self.navigateToSearch()
        XCTAssertTrue(self.waitForPage(titled: "Search"))

        self.navigateToExplore()
        XCTAssertTrue(self.waitForPage(titled: "Explore"))

        self.navigateToHome()
        XCTAssertTrue(self.waitForPage(titled: "Home"))
    }

    func testSelectedTabFollowsNavigation() {
        self.launchDefault()

        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        let exploreTab = self.app.buttons[TestAccessibilityID.TabBar.exploreTab].firstMatch
        let selected = NSPredicate(format: "exists == true AND isSelected == true")
        let notSelected = NSPredicate(format: "exists == true AND isSelected == false")

        self.navigateToExplore()
        XCTAssertTrue(self.waitFor(exploreTab, toMatch: selected, "the Explore tab is selected"))
        XCTAssertTrue(self.waitFor(homeTab, toMatch: notSelected, "the Home tab is no longer selected"))

        self.navigateToHome()
        XCTAssertTrue(self.waitFor(homeTab, toMatch: selected, "the Home tab is selected"))
        XCTAssertTrue(self.waitFor(exploreTab, toMatch: notSelected, "the Explore tab is no longer selected"))
    }

    // MARK: - Reselecting a Tab

    func testReselectingTabPopsToItsFirstPage() {
        self.launchWithMockLibrary(playlistCount: 3)

        self.navigateToLibrary()
        XCTAssertTrue(self.waitForPage(titled: "Library"))

        // Library cards expose one button, labeled like "Playlist 0, 10 songs".
        let playlistCard = self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Playlist 0")).firstMatch
        XCTAssertTrue(self.waitForHittable(playlistCard, timeout: 15), "The mock playlist should be in the Library")
        playlistCard.click()
        XCTAssertTrue(self.waitForPage(titled: "Playlist 0"), "The playlist should open on the Library tab")

        // Clicking the selected tab again goes back to its first page.
        self.navigateToLibrary()

        XCTAssertTrue(self.waitForPageToClose(titled: "Playlist 0"), "Reselecting Library should leave the playlist")
        XCTAssertTrue(self.waitForPage(titled: "Library"), "Reselecting Library should show its first page")
    }

    // MARK: - Back and Forward

    func testForwardReopensWhatBackClosed() {
        self.launchWithMockLibrary(playlistCount: 3)

        self.navigateToLibrary()
        XCTAssertTrue(self.waitForPage(titled: "Library"))
        let back = self.app.buttons[TestAccessibilityID.MainWindow.backButton].firstMatch
        let forward = self.app.buttons[TestAccessibilityID.MainWindow.forwardButton].firstMatch
        // As in Safari, Back and Forward show only when they can be used.
        XCTAssertFalse(back.exists, "Back shouldn't show on a section's first page")
        XCTAssertFalse(forward.exists, "Forward shouldn't show before Back closed anything")

        let playlistCard = self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Playlist 0")).firstMatch
        XCTAssertTrue(self.waitForHittable(playlistCard, timeout: 15), "The mock playlist should be in the Library")
        playlistCard.click()
        XCTAssertTrue(self.waitForPage(titled: "Playlist 0"), "The playlist should open on the Library tab")

        XCTAssertTrue(self.waitForHittable(back), "Back should show on the playlist")
        back.click()
        XCTAssertTrue(self.waitForPageToClose(titled: "Playlist 0"), "Back should leave the playlist")

        XCTAssertTrue(self.waitForHittable(forward), "Forward should show after Back")
        forward.click()
        XCTAssertTrue(self.waitForPage(titled: "Playlist 0"), "Forward should open the playlist again")
        XCTAssertTrue(self.waitForElementToDisappear(forward), "Forward should go once there's nothing to reopen")
    }

    // MARK: - Search

    func testSearchOpensFromToolbarButton() {
        self.launchDefault()

        self.navigateToSearch()

        XCTAssertTrue(self.waitForPage(titled: "Search"), "The Search button should show Search")
        let searchField = self.app.textFields[TestAccessibilityID.Search.searchField]
        XCTAssertTrue(self.waitForElement(searchField), "Search field should exist")
    }

    /// A second click of the Search button leaves Search the way it came.
    func testSearchButtonGoesBackToThePageSearchCovered() {
        self.launchDefault()

        self.navigateToExplore()
        XCTAssertTrue(self.waitForPage(titled: "Explore"))
        self.navigateToSearch()
        XCTAssertTrue(self.waitForPage(titled: "Search"))

        self.navigateToSearch()

        XCTAssertTrue(self.waitForPage(titled: "Explore"), "The second click should go back to Explore")
    }

    // MARK: - Tabs in Bar

    /// Moods & Genres, like New Releases and Podcasts, is off the bar until
    /// the account menu's Tabs in Bar turns it on. The test turns it off
    /// again, since the tab layout is saved.
    func testTabsInBarTurnsOnAnOffByDefaultTab() {
        self.launchDefault()

        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 15), "Home tab should exist")
        let moodsTab = self.app.buttons[TestAccessibilityID.TabBar.moodsAndGenresTab].firstMatch
        XCTAssertFalse(
            moodsTab.exists,
            "Moods & Genres should start off the bar; turn it off in Tabs in Bar if an earlier run left it on"
        )

        self.toggleTabInBar("Moods & Genres")
        // The tab layout is saved: put it back even if a check below fails.
        self.addTeardownBlock { @MainActor [weak self] in
            guard let self, self.app.buttons[TestAccessibilityID.TabBar.moodsAndGenresTab].firstMatch.exists else { return }
            self.toggleTabInBar("Moods & Genres")
        }
        XCTAssertTrue(self.waitForHittable(moodsTab), "Turning Moods & Genres on in Tabs in Bar should add its tab")

        moodsTab.click()
        XCTAssertTrue(self.waitForPage(titled: "Moods & Genres"), "The new tab should show Moods & Genres")

        self.toggleTabInBar("Moods & Genres")
        XCTAssertTrue(
            self.waitForElementToDisappear(moodsTab),
            "Turning Moods & Genres off in Tabs in Bar should take its tab out of the bar"
        )
    }

    // MARK: - YouTube

    func testYouTubeTabBarShowsDefaultTabs() {
        self.setLaunchArgument("-settings.appSource", "video")
        self.launchDefault()

        let homeTab = self.app.buttons[TestAccessibilityID.YouTubeTabBar.tab("Home")].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 15), "YouTube's Home tab should exist")

        for section in ["Subscriptions", "Watch Later", "History", "Playlists", "Shorts"] {
            XCTAssertTrue(
                self.app.buttons[TestAccessibilityID.YouTubeTabBar.tab(section)].firstMatch.exists,
                "\(section) should be a YouTube tab by default"
            )
        }
        for section in ["Explore", "Liked Videos"] {
            XCTAssertFalse(
                self.app.buttons[TestAccessibilityID.YouTubeTabBar.tab(section)].firstMatch.exists,
                "\(section) should be off YouTube's bar by default"
            )
        }

        XCTAssertTrue(
            self.app.buttons[TestAccessibilityID.YouTubeTabBar.searchButton].firstMatch.exists,
            "Search should be a toolbar button in YouTube too"
        )

        // Home, as it is by default: the categories are a row of buttons, All first.
        XCTAssertTrue(
            self.app.buttons[TestAccessibilityID.YouTubeContent.homeCategoryAll].firstMatch
                .waitForExistence(timeout: 15),
            "Home should show its categories as buttons, All first"
        )
        XCTAssertTrue(
            self.app.descendants(matching: .any)[TestAccessibilityID.YouTubeContent.homeCategories].firstMatch.exists,
            "Home's category buttons should be one row"
        )
        XCTAssertFalse(
            self.app.buttons[TestAccessibilityID.TabBar.chartsTab].firstMatch.exists,
            "YouTube Music's tabs should leave the bar in YouTube"
        )

        // The app shows both experiences by default, so the button to YouTube
        // Music sits beside Search; there's none to YouTube, which is on screen.
        XCTAssertTrue(
            self.app.buttons[TestAccessibilityID.SourceSwitcher.music].firstMatch.exists,
            "The button to YouTube Music should exist"
        )
        XCTAssertFalse(
            self.app.buttons[TestAccessibilityID.SourceSwitcher.video].firstMatch.exists,
            "There should be no button to YouTube while it's on screen"
        )
    }

    /// View → Explore (⌘2) opens YouTube's Explore whether or not it's a tab.
    func testViewMenuOpensYouTubeExploreWithoutItsTab() {
        self.setLaunchArgument("-settings.appSource", "video")
        self.launchDefault()

        let homeTab = self.app.buttons[TestAccessibilityID.YouTubeTabBar.tab("Home")].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 15), "YouTube's Home tab should exist")

        let viewMenu = self.app.menuBars.menuBarItems["View"]
        XCTAssertTrue(self.waitForHittable(viewMenu), "The View menu should exist")
        viewMenu.click()
        let exploreItem = viewMenu.menuItems["Explore"]
        XCTAssertTrue(self.waitForHittable(exploreItem), "The View menu should offer Explore")
        exploreItem.click()

        XCTAssertTrue(self.waitForPage(titled: "Explore"), "View → Explore should open YouTube's Explore")
        XCTAssertFalse(
            self.app.buttons[TestAccessibilityID.YouTubeTabBar.tab("Explore")].firstMatch.exists,
            "Opening Explore from the View menu shouldn't add it to the bar"
        )
    }
}
