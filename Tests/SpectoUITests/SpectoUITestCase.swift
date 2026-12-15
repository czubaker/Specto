@preconcurrency import XCTest

// MARK: - TestAccessibilityID

/// Accessibility identifiers matching those in AccessibilityID enum.
/// Duplicated here to avoid import issues with the app target.
enum TestAccessibilityID {
    /// The YouTube Music tabs in the middle of the main window's toolbar
    /// (ADR-0052). They kept the sidebar rows' identifiers, so the values
    /// still say `sidebar`.
    enum TabBar {
        static let homeTab = "sidebar.home"
        static let exploreTab = "sidebar.explore"
        static let chartsTab = "sidebar.charts"
        static let likedMusicTab = "sidebar.likedMusic"
        static let libraryTab = "sidebar.library"
        static let historyTab = "sidebar.history"
        /// Off until the account menu's Tabs in Bar turns them on.
        static let moodsAndGenresTab = "sidebar.moodsAndGenres"
        static let newReleasesTab = "sidebar.newReleases"
        static let podcastsTab = "sidebar.podcasts"
        /// The toolbar's Search button: Search isn't a tab.
        static let searchButton = "sidebar.search"
        /// The menu at the end of the tabs that holds the ones that don't fit.
        static let moreMenu = "tabBar.more"
    }

    /// The YouTube tabs, which kept the YouTube sidebar's identifiers.
    enum YouTubeTabBar {
        static let searchButton = "youtubeSidebar.Search"

        /// The tab for a section by its ID, such as `Home` or `Watch Later`.
        static func tab(_ sectionID: String) -> String {
            "youtubeSidebar.\(sectionID)"
        }
    }

    /// YouTube's Home.
    enum YouTubeContent {
        static let homeCategories = "youtubeContent.homeCategories"
        static let homeCategoryAll = "youtubeContent.homeCategoryAll"
    }

    /// The toolbar's button to the other source, beside Search. It kept the
    /// sidebar toggle's identifiers: the one for the source it opens.
    enum SourceSwitcher {
        static let music = "sidebar.sourceToggle.music"
        static let video = "sidebar.sourceToggle.video"
    }

    enum Home {
        static let container = "homeView"
        static let scrollView = "homeView.scrollView"
    }

    enum Search {
        static let searchField = "searchView.searchField"
        static let clearButton = "searchView.clearButton"
        static let suggestionsContainer = "searchView.suggestions"

        static func suggestion(index: Int) -> String {
            "searchView.suggestion.\(index)"
        }

        static func resultRow(index: Int) -> String {
            "searchView.result.\(index)"
        }
    }

    enum MainWindow {
        static let container = "mainWindow"
        static let commandBarInput = "mainWindow.commandBarInput"
        /// The toolbar's Back and Forward, at its leading end.
        static let backButton = "mainWindow.back"
        static let forwardButton = "mainWindow.forward"
    }

    enum PlayerBar {
        static let miniPlayerButton = "playerBar.miniPlayer"
        static let videoButton = "playerBar.video"
        static let volumeSlider = "playerBar.volumeSlider"
    }

    enum VideoWindow {
        static let container = "videoWindow"
    }

    enum Lyrics {
        static let fallbackPanel = "lyrics.fallbackPanel"
    }

    // MARK: - Account Menu

    /// The account avatar at the toolbar's trailing end, which opens the
    /// account menu. It kept the sidebar profile's identifiers, one for each
    /// state of the account.
    enum AccountMenu {
        /// Signed in with the account loaded, or browsing as a guest.
        static let button = "sidebarProfile.profileButton"
        static let loadingState = "sidebarProfile.loading"
        static let loggedOutState = "sidebarProfile.loggedOut"
    }

    // MARK: - Account Switcher

    /// The account menu's Switch Account submenu and Sign Out item.
    enum AccountSwitcher {
        static let guestModeRow = "accountSwitcher.guestMode"
        static let signOutButton = "accountSwitcher.signOut"

        static func accountRow(index: Int) -> String {
            "accountSwitcher.account.\(index)"
        }
    }
}

// MARK: - SpectoUITestCase

/// Base class for Specto UI tests.
/// Provides common setup, launch configuration, and helper methods.
@MainActor
class SpectoUITestCase: XCTestCase {
    /// The application under test.
    var app: XCUIApplication!

    // MARK: - Setup / Teardown

    override func setUpWithError() throws {
        try super.setUpWithError()

        // Stop immediately when a failure occurs
        continueAfterFailure = false

        // Create new app instance pointing to installed Specto.app
        let appURL = URL(fileURLWithPath: "/Applications/Specto.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
            self.app = XCUIApplication(url: appURL)
        } else {
            self.app = XCUIApplication(bundleIdentifier: "com.czubaker.Specto")
        }

        // Every flag gets a value: launch arguments are read as `-key value`
        // pairs, and a word left without a key opens as a document, which
        // keeps Specto from opening its window. The app only checks that the
        // flags are present.
        self.app.launchArguments += ["-UITestMode", "YES", "-SkipAuth", "YES"]

        // Start in YouTube Music whatever an earlier test or the installed
        // app saved: a launch argument overrides the saved setting for this
        // launch without replacing it.
        self.app.launchArguments += ["-settings.appSource", "music"]

        // Also set via environment (more reliable with XCUIApplication(url:))
        self.app.launchEnvironment["UI_TEST_MODE"] = "1"
        self.app.launchEnvironment["SKIP_AUTH"] = "1"
    }

    override func tearDownWithError() throws {
        self.app = nil
        try super.tearDownWithError()
    }

    // MARK: - Launch Arguments

    /// Sets a `-key value` launch argument, replacing the value already set
    /// for `key`.
    func setLaunchArgument(_ key: String, _ value: String) {
        if let index = self.app.launchArguments.firstIndex(of: key),
           index + 1 < self.app.launchArguments.count
        {
            self.app.launchArguments[index + 1] = value
        } else {
            self.app.launchArguments += [key, value]
        }
    }

    /// Removes a `-key value` launch argument together with its value.
    func removeLaunchArgument(_ key: String) {
        guard let index = self.app.launchArguments.firstIndex(of: key) else { return }
        let end = min(index + 1, self.app.launchArguments.count - 1)
        self.app.launchArguments.removeSubrange(index ... end)
    }

    // MARK: - Launch Helpers

    /// Launches the app with mock home sections.
    func launchWithMockHome(sectionCount: Int = 3, itemsPerSection: Int = 5) {
        let sections = (0 ..< sectionCount).map { sectionIndex in
            [
                "id": "section-\(sectionIndex)",
                "title": "Test Section \(sectionIndex)",
                "items": (0 ..< itemsPerSection).map { itemIndex in
                    [
                        "type": "song",
                        "id": "song-\(sectionIndex)-\(itemIndex)",
                        "title": "Song \(itemIndex)",
                        "artist": "Artist \(itemIndex)",
                        "videoId": "video-\(sectionIndex)-\(itemIndex)",
                    ]
                },
            ]
        }

        if let jsonData = try? JSONSerialization.data(withJSONObject: sections),
           let jsonString = String(data: jsonData, encoding: .utf8)
        {
            self.app.launchEnvironment["MOCK_HOME_SECTIONS"] = jsonString
        }

        self.app.launch()
    }

    /// Launches the app with mock search results.
    func launchWithMockSearch(songCount: Int = 5) {
        let songs = (0 ..< songCount).map { index in
            [
                "id": "search-song-\(index)",
                "title": "Search Result \(index)",
                "artist": "Search Artist \(index)",
                "videoId": "search-video-\(index)",
                "albumId": "MPREbSearchAlbum\(index)",
                "albumTitle": "Search Album \(index)",
            ]
        }

        if let jsonData = try? JSONSerialization.data(withJSONObject: ["songs": songs]),
           let jsonString = String(data: jsonData, encoding: .utf8)
        {
            self.app.launchEnvironment["MOCK_SEARCH_RESULTS"] = jsonString
        }

        self.app.launch()
    }

    /// Launches the app with mock library playlists.
    func launchWithMockLibrary(playlistCount: Int = 3) {
        let playlists = (0 ..< playlistCount).map { index in
            [
                "id": "playlist-\(index)",
                "title": "Playlist \(index)",
                "trackCount": 10 + index,
            ]
        }

        if let jsonData = try? JSONSerialization.data(withJSONObject: playlists),
           let jsonString = String(data: jsonData, encoding: .utf8)
        {
            self.app.launchEnvironment["MOCK_PLAYLISTS"] = jsonString
        }

        self.app.launch()
    }

    /// Launches the app with a mock current track (player has something playing).
    func launchWithMockPlayer(isPlaying: Bool = true, hasVideo: Bool = false) {
        let track: [String: Any] = [
            "id": "current-track",
            "title": "Now Playing Song",
            "artist": "Current Artist",
            "videoId": "current-video",
            "duration": 180,
            "hasVideo": hasVideo,
        ]

        if let jsonData = try? JSONSerialization.data(withJSONObject: track),
           let jsonString = String(data: jsonData, encoding: .utf8)
        {
            self.app.launchEnvironment["MOCK_CURRENT_TRACK"] = jsonString
        }
        self.app.launchEnvironment["MOCK_IS_PLAYING"] = isPlaying ? "true" : "false"
        self.app.launchEnvironment["MOCK_HAS_VIDEO"] = hasVideo ? "true" : "false"

        self.app.launch()
    }

    /// Launches the app with a mock current track that has video available.
    func launchWithMockPlayerWithVideo(isPlaying: Bool = true) {
        self.launchWithMockPlayer(isPlaying: isPlaying, hasVideo: true)
    }

    /// Launches the app with default configuration (logged in, no specific mock data).
    func launchDefault() {
        self.app.launch()
    }

    // MARK: - Wait Helpers

    /// Waits for an element to exist with a timeout.
    @discardableResult
    func waitForElement(
        _ element: XCUIElement,
        timeout: TimeInterval = 5,
        file: StaticString = #file,
        line: UInt = #line
    ) -> Bool {
        let predicate = NSPredicate(format: "exists == true")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)

        if result != .completed {
            XCTFail("Timed out waiting for element: \(element)", file: file, line: line)
            return false
        }
        return true
    }

    /// Waits for an element to be hittable (visible and interactable).
    @discardableResult
    func waitForHittable(
        _ element: XCUIElement,
        timeout: TimeInterval = 5,
        file: StaticString = #file,
        line: UInt = #line
    ) -> Bool {
        let predicate = NSPredicate(format: "isHittable == true")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)

        if result != .completed {
            XCTFail("Timed out waiting for element to be hittable: \(element)", file: file, line: line)
            return false
        }
        return true
    }

    /// Waits for an element to disappear with a timeout.
    @discardableResult
    func waitForElementToDisappear(
        _ element: XCUIElement,
        timeout: TimeInterval = 5,
        file: StaticString = #file,
        line: UInt = #line
    ) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)

        if result != .completed {
            XCTFail("Timed out waiting for element to disappear: \(element)", file: file, line: line)
            return false
        }
        return true
    }

    /// Waits for an element to match `predicate`, such as
    /// `exists == true AND label CONTAINS %@`. Test `exists` first before
    /// another attribute: reading one of an element that is gone fails the
    /// test.
    @discardableResult
    func waitFor(
        _ element: XCUIElement,
        toMatch predicate: NSPredicate,
        timeout: TimeInterval = 10,
        _ description: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)

        if result != .completed {
            XCTFail("Timed out waiting until \(description): \(element)", file: file, line: line)
            return false
        }
        return true
    }

    // MARK: - Page Helpers

    /// The page named `title`, while it's on screen. The toolbar doesn't
    /// show a page's name any more (ADR-0052), but the main window still
    /// takes each page's navigation title, and pages with a header, such as
    /// a playlist's, also show it as text.
    func page(titled title: String) -> XCUIElement {
        self.app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %lu AND title == %@) OR (elementType == %lu AND (label == %@ OR value == %@))",
            XCUIElement.ElementType.window.rawValue, title,
            XCUIElement.ElementType.staticText.rawValue, title, title
        )).firstMatch
    }

    /// Waits for the page named `title` to be on screen.
    @discardableResult
    func waitForPage(
        titled title: String,
        timeout: TimeInterval = 10,
        file: StaticString = #file,
        line: UInt = #line
    ) -> Bool {
        self.waitForElement(self.page(titled: title), timeout: timeout, file: file, line: line)
    }

    /// Waits for the page named `title` to leave the screen.
    @discardableResult
    func waitForPageToClose(
        titled title: String,
        timeout: TimeInterval = 10,
        file: StaticString = #file,
        line: UInt = #line
    ) -> Bool {
        self.waitForElementToDisappear(self.page(titled: title), timeout: timeout, file: file, line: line)
    }

    // MARK: - Navigation Helpers

    /// Clicks a tab in the toolbar's tab bar by accessibility identifier.
    func navigateToTab(_ accessibilityID: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = self.app.buttons[accessibilityID].firstMatch

        guard tab.waitForExistence(timeout: 15) else {
            XCTFail("Tab '\(accessibilityID)' never appeared in the toolbar", file: file, line: line)
            return
        }

        // Then wait for it to be hittable (may need time for layout)
        if self.waitForHittable(tab, timeout: 10, file: file, line: line) {
            tab.click()
        }
    }

    /// Navigates to Home with its tab.
    func navigateToHome() {
        self.navigateToTab(TestAccessibilityID.TabBar.homeTab)
    }

    /// Opens Search with the toolbar's Search button, which also puts the
    /// cursor in the search field. Clicking it again on Search goes back to
    /// the page Search covered.
    func navigateToSearch() {
        self.navigateToTab(TestAccessibilityID.TabBar.searchButton)
    }

    /// Navigates to Explore with its tab.
    func navigateToExplore() {
        self.navigateToTab(TestAccessibilityID.TabBar.exploreTab)
    }

    /// Navigates to Library with its tab.
    func navigateToLibrary() {
        self.navigateToTab(TestAccessibilityID.TabBar.libraryTab)
    }

    /// Navigates to Liked Music with its tab.
    func navigateToLikedMusic() {
        self.navigateToTab(TestAccessibilityID.TabBar.likedMusicTab)
    }

    // MARK: - Menu Helpers

    /// A `Menu` in the toolbar, such as the account avatar or the tab bar's
    /// More. SwiftUI reports a plain-styled menu as a menu button; pop-up
    /// and plain buttons are matched too, in case a macOS release reports it
    /// as one of those.
    func menuButton(_ identifier: String) -> XCUIElement {
        self.app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND (elementType == %lu OR elementType == %lu OR elementType == %lu)",
            identifier,
            XCUIElement.ElementType.menuButton.rawValue,
            XCUIElement.ElementType.popUpButton.rawValue,
            XCUIElement.ElementType.button.rawValue
        )).firstMatch
    }

    /// A menu item by its identifier or the start of its title (an item
    /// with a second line may report both lines as its title), inside
    /// `scope`, such as the item that opens a submenu, or anywhere in the
    /// app. The menu bar's items are in the app too, so a title the menu bar
    /// shares needs a scope.
    func menuItem(_ title: String, identifier: String? = nil, in scope: XCUIElement? = nil) -> XCUIElement {
        let items = scope?.menuItems ?? self.app.menuItems
        let byTitle = NSPredicate(format: "title BEGINSWITH %@ OR label BEGINSWITH %@", title, title)
        guard let identifier else {
            return items.matching(byTitle).firstMatch
        }
        let byIdentifier = NSPredicate(format: "identifier == %@", identifier)
        return items.matching(NSCompoundPredicate(orPredicateWithSubpredicates: [byIdentifier, byTitle])).firstMatch
    }

    /// Opens the submenu of the open menu's item titled `title` and returns
    /// that item, to scope queries for the submenu's items.
    @discardableResult
    func openSubmenu(_ title: String, file: StaticString = #file, line: UInt = #line) -> XCUIElement {
        let item = self.menuItem(title)
        if self.waitForHittable(item, timeout: 5, file: file, line: line) {
            item.click()
        }
        return item
    }

    // MARK: - Account Menu Helpers

    /// The account avatar at the toolbar's trailing end, by the identifier
    /// of the account's state.
    func accountMenuButton(_ identifier: String = TestAccessibilityID.AccountMenu.button) -> XCUIElement {
        self.menuButton(identifier)
    }

    /// The account menu's Tabs in Bar item. Every state of the menu has it
    /// and the menu bar doesn't, so it shows whether the menu is open.
    var tabsInBarMenuItem: XCUIElement {
        self.menuItem("Tabs in Bar")
    }

    /// Clicks the account avatar and waits for its menu.
    @discardableResult
    func openAccountMenu(
        _ identifier: String = TestAccessibilityID.AccountMenu.button,
        file: StaticString = #file,
        line: UInt = #line
    ) -> Bool {
        let button = self.accountMenuButton(identifier)
        guard self.waitForHittable(button, timeout: 30, file: file, line: line) else { return false }
        button.click()
        return self.waitForElement(self.tabsInBarMenuItem, timeout: 10, file: file, line: line)
    }

    /// Turns a tab on or off with the account menu's Tabs in Bar, the way
    /// to reach the tabs that are off by default (Moods & Genres, New
    /// Releases, and Podcasts in Music) from the tab bar. The setting is
    /// saved, so a test that turns a tab on turns it off again.
    func toggleTabInBar(_ title: String, file: StaticString = #file, line: UInt = #line) {
        guard self.openAccountMenu(file: file, line: line) else { return }
        let tabsInBar = self.openSubmenu("Tabs in Bar", file: file, line: line)
        let tab = self.menuItem(title, in: tabsInBar)
        if self.waitForHittable(tab, timeout: 5, file: file, line: line) {
            tab.click()
        }
    }
}
