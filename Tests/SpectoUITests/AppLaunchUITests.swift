import XCTest

/// UI tests that verify the app launches correctly.
@MainActor
final class AppLaunchUITests: SpectoUITestCase {
    // MARK: - App Launch

    func testAppLaunchesSuccessfully() {
        launchDefault()

        // App should launch and show main window
        XCTAssertGreaterThan(app.windows.count, 0, "App should have at least one window")
    }

    func testAppShowsMainWindowAfterLaunch() {
        launchDefault()

        // The main window's toolbar shows the section tabs and Search.
        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 10), "The toolbar's tabs should be visible")

        let searchButton = self.app.buttons[TestAccessibilityID.TabBar.searchButton].firstMatch
        XCTAssertTrue(searchButton.exists, "The toolbar's Search button should be visible")
    }

    func testAppDefaultsToHomeView() {
        launchDefault()

        // Home is the default selected view
        XCTAssertTrue(self.waitForPage(titled: "Home", timeout: 10), "Home should be the default view")
    }

    // MARK: - Window Properties

    func testWindowHasMinimumSize() {
        launchDefault()

        guard let window = app.windows.firstMatch.frame as CGRect? else {
            XCTFail("No window found")
            return
        }

        // Minimum size is 900x600 as per MainWindow
        XCTAssertGreaterThanOrEqual(window.width, 900, "Window width should be at least 900")
        XCTAssertGreaterThanOrEqual(window.height, 600, "Window height should be at least 600")
    }

    // MARK: - UI Test Mode Verification

    func testAppRunsInUITestMode() {
        // This test verifies the app responds to the base class's UI test launch arguments
        app.launch()

        // Should skip auth and go directly to main content
        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        XCTAssertTrue(waitForElement(homeTab, timeout: 10), "Should skip auth and show main content")
    }

    // MARK: - Mock Data Loading

    func testAppAcceptsMockEnvironmentVariables() {
        // Configure mock home data
        let mockSections = [
            ["id": "test-section", "title": "Test Section", "items": []],
        ]

        if let jsonData = try? JSONSerialization.data(withJSONObject: mockSections),
           let jsonString = String(data: jsonData, encoding: .utf8)
        {
            app.launchEnvironment["MOCK_HOME_SECTIONS"] = jsonString
        }

        app.launch()

        // App should launch successfully with mock data
        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        XCTAssertTrue(waitForElement(homeTab, timeout: 10))
    }

    // MARK: - Keyboard Shortcuts

    func testKeyboardShortcutNavigation() {
        launchDefault()

        // Wait for app to be ready
        let homeTab = self.app.buttons[TestAccessibilityID.TabBar.homeTab].firstMatch
        XCTAssertTrue(waitForElement(homeTab, timeout: 10))

        // View → Explore, Library, and Home (⌘2, ⌘3, ⌘1) open their pages, tabs or not.
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(self.waitForPage(titled: "Explore"), "Cmd+2 should open Explore")

        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(self.waitForPage(titled: "Library"), "Cmd+3 should open Library")

        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(self.waitForPage(titled: "Home"), "Cmd+1 should open Home")
    }
}
