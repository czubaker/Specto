import XCTest

/// UI tests for the account menu: the avatar at the toolbar's trailing end,
/// whose menu holds the account, its Switch Account submenu, guest mode, and
/// Sign Out. It replaced the sidebar's profile and its account switcher
/// popover (ADR-0052).
///
/// > ⚠️ **Ask permission before running UI tests** — UI tests launch the app and can be disruptive.
@MainActor
final class AccountSwitcherUITests: SpectoUITestCase {
    // MARK: - Avatar

    /// Verifies the avatar appears in the toolbar when logged in.
    func testAccountMenuButtonShowsWhenLoggedIn() {
        self.launchWithMockAccounts()

        XCTAssertTrue(
            self.accountMenuButton().waitForExistence(timeout: 30),
            "The account avatar should exist when logged in"
        )
    }

    /// Verifies the avatar shows its loading state while the account is being fetched.
    func testAccountMenuButtonShowsLoadingStateWhileFetchingAccount() {
        self.app.launchEnvironment["MOCK_ACCOUNT_LOADING_DELAY"] = "true"
        self.app.launch()

        // The loading state lasts until the delayed account arrives.
        let loadingState = self.accountMenuButton(TestAccessibilityID.AccountMenu.loadingState)
        XCTAssertTrue(
            loadingState.waitForExistence(timeout: 5) || self.accountMenuButton().exists,
            "Either the loading avatar or the account's avatar should be visible"
        )
    }

    /// Verifies the avatar shows the signed-out state, whose menu offers Sign In instead of the account.
    func testAccountMenuOffersSignInWhenSignedOut() {
        self.removeLaunchArgument("-SkipAuth")
        self.app.launchEnvironment["SKIP_AUTH"] = "0"
        self.app.launchEnvironment["MOCK_LOGGED_OUT"] = "true"
        self.app.launch()

        let loggedOutState = self.accountMenuButton(TestAccessibilityID.AccountMenu.loggedOutState)
        XCTAssertTrue(
            loggedOutState.waitForExistence(timeout: 15),
            "The signed-out avatar should be visible when not authenticated"
        )

        guard self.openAccountMenu(TestAccessibilityID.AccountMenu.loggedOutState) else { return }

        XCTAssertTrue(self.menuItem("Sign In").exists, "The signed-out menu should offer Sign In")
        XCTAssertFalse(
            self.menuItem("Sign Out", identifier: TestAccessibilityID.AccountSwitcher.signOutButton).exists,
            "The signed-out menu shouldn't offer Sign Out"
        )
        XCTAssertFalse(self.menuItem("Switch Account").exists, "The signed-out menu shouldn't offer Switch Account")
    }

    // MARK: - Menu

    /// Verifies clicking the avatar opens the account menu with its account items.
    func testClickingAvatarOpensAccountMenu() {
        self.launchWithMockAccounts(accountCount: 2)

        guard self.openAccountMenu() else { return }

        XCTAssertTrue(self.menuItem("Switch Account").exists, "The account menu should offer Switch Account")
        XCTAssertTrue(
            self.menuItem("Sign Out", identifier: TestAccessibilityID.AccountSwitcher.signOutButton).exists,
            "The account menu should offer Sign Out"
        )
    }

    /// Verifies the menu starts with a header naming the current account.
    func testAccountMenuShowsCurrentAccountHeader() {
        self.launchWithMockAccounts(accountCount: 2)

        guard self.openAccountMenu() else { return }

        // The header comes first, before the Switch Account submenu lists the account again.
        let header = self.menuItem("Test User")
        XCTAssertTrue(header.exists, "The account menu should name the current account")
        XCTAssertFalse(header.isEnabled, "The account's name is a header, not an action")
    }

    /// Verifies Switch Account offers Guest Mode even with one account.
    func testSwitchAccountOffersGuestModeWithSingleAccount() {
        self.launchWithMockAccounts(accountCount: 1)

        guard self.openAccountMenu() else { return }
        let switchAccount = self.openSubmenu("Switch Account")

        let guestMode = self.menuItem("Guest Mode", identifier: TestAccessibilityID.AccountSwitcher.guestModeRow, in: switchAccount)
        XCTAssertTrue(self.waitForElement(guestMode), "Switch Account should offer Guest Mode with a single account")
        XCTAssertTrue(
            self.menuItem("Test User", identifier: TestAccessibilityID.AccountSwitcher.accountRow(index: 0), in: switchAccount).exists,
            "Switch Account should list the single account"
        )
    }

    /// Verifies Switch Account lists every available account.
    func testSwitchAccountListsEveryAccount() {
        self.launchWithMockAccounts(accountCount: 3)

        guard self.openAccountMenu() else { return }
        let switchAccount = self.openSubmenu("Switch Account")

        let names = ["Test User", "Brand Account 1", "Account 2"]
        for (index, name) in names.enumerated() {
            let row = self.menuItem(name, identifier: TestAccessibilityID.AccountSwitcher.accountRow(index: index), in: switchAccount)
            XCTAssertTrue(self.waitForElement(row), "Switch Account should list \(name)")
        }
    }

    /// Verifies the current account is listed first, and can be picked.
    func testSwitchAccountListsCurrentAccountFirst() {
        self.launchWithMockAccounts(accountCount: 2)

        guard self.openAccountMenu() else { return }
        let switchAccount = self.openSubmenu("Switch Account")

        let currentRow = self.menuItem("Test User", identifier: TestAccessibilityID.AccountSwitcher.accountRow(index: 0), in: switchAccount)
        XCTAssertTrue(self.waitForElement(currentRow), "The current account should be the first row")
        XCTAssertTrue(currentRow.isEnabled, "The current account's row should be enabled")
    }

    /// Verifies brand accounts are listed beside the personal account.
    func testSwitchAccountListsBrandAccounts() {
        self.launchWithMockAccounts(accountCount: 2, includeBrandAccount: true)

        guard self.openAccountMenu() else { return }
        let switchAccount = self.openSubmenu("Switch Account")

        let personalRow = self.menuItem("Test User", identifier: TestAccessibilityID.AccountSwitcher.accountRow(index: 0), in: switchAccount)
        let brandRow = self.menuItem("Brand Account 1", identifier: TestAccessibilityID.AccountSwitcher.accountRow(index: 1), in: switchAccount)
        XCTAssertTrue(self.waitForElement(personalRow), "The personal account should be listed")
        XCTAssertTrue(brandRow.exists, "The brand account should be listed")
    }

    // MARK: - Account Switching

    /// Verifies switching accounts updates the avatar.
    func testSwitchingAccountUpdatesAvatar() {
        self.launchWithMockAccounts(accountCount: 2, includeBrandAccount: true)

        let avatar = self.accountMenuButton()
        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Test User"), timeout: 30, "the avatar names Test User"),
            "The avatar should name the current account before switching"
        )

        self.selectAccount(index: 1, named: "Brand Account 1")

        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Brand Account 1"), "the avatar names Brand Account 1"),
            "The avatar should name the selected account after switching"
        )
    }

    /// Verifies switching accounts refreshes the page on screen.
    func testSwitchingAccountRefreshesContent() {
        self.launchWithMockAccounts(accountCount: 2)

        // First navigate to Library (user-specific content)
        self.navigateToLibrary()
        XCTAssertTrue(self.waitForPage(titled: "Library"), "Library should be on screen before switching")

        self.selectAccount(index: 1, named: "Brand Account 1")
        _ = self.tabsInBarMenuItem.waitForNonExistence(timeout: 5)

        // Content should refresh - look for loading indicator or refreshed content
        let loadingIndicator = self.app.progressIndicators.firstMatch
        let contentLoaded = self.app.scrollViews.firstMatch.waitForExistence(timeout: 10)

        XCTAssertTrue(
            contentLoaded || loadingIndicator.exists,
            "Library content should show loading or refreshed state after account switch"
        )
    }

    // MARK: - Closing the Menu

    /// Verifies clicking outside the menu closes it.
    func testClickingOutsideClosesAccountMenu() {
        self.launchWithMockAccounts(accountCount: 2)

        guard self.openAccountMenu() else { return }

        // The menu hangs from the toolbar's trailing end; click the page's far side.
        self.app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)).click()

        XCTAssertTrue(
            self.waitForElementToDisappear(self.tabsInBarMenuItem, timeout: 3),
            "The account menu should close when clicking outside"
        )
    }

    /// Verifies pressing Escape closes the menu.
    func testPressingEscapeClosesAccountMenu() {
        self.launchWithMockAccounts(accountCount: 2)

        guard self.openAccountMenu() else { return }

        self.app.typeKey(.escape, modifierFlags: [])

        XCTAssertTrue(
            self.waitForElementToDisappear(self.tabsInBarMenuItem, timeout: 3),
            "The account menu should close when pressing Escape"
        )
    }

    /// Verifies picking an account closes the menu.
    func testSelectingAccountClosesAccountMenu() {
        self.launchWithMockAccounts(accountCount: 2)

        // Pick the first account, which is already selected.
        self.selectAccount(index: 0, named: "Test User")

        XCTAssertTrue(
            self.waitForElementToDisappear(self.tabsInBarMenuItem),
            "The account menu should close after selecting an account"
        )
    }

    // MARK: - Guest Mode

    /// Verifies Guest Mode from Switch Account, then picking the account again to leave it.
    func testGuestModeFromSwitchAccountAndBack() {
        self.launchWithMockAccounts(accountCount: 2)

        let avatar = self.accountMenuButton()
        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Test User"), timeout: 30, "the avatar names Test User"),
            "The avatar should name the account before guest mode"
        )

        guard self.openAccountMenu() else { return }
        let switchAccount = self.openSubmenu("Switch Account")
        let guestMode = self.menuItem("Guest Mode", identifier: TestAccessibilityID.AccountSwitcher.guestModeRow, in: switchAccount)
        guard self.waitForHittable(guestMode) else { return }
        guestMode.click()

        // The avatar keeps its identifier and says it's browsing as a guest.
        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Guest mode"), "the avatar shows guest mode"),
            "Picking Guest Mode should switch the avatar to guest mode"
        )

        // Guest mode keeps the session, so the menu still offers Sign Out.
        guard self.openAccountMenu() else { return }
        let signOut = self.menuItem("Sign Out", identifier: TestAccessibilityID.AccountSwitcher.signOutButton)
        XCTAssertTrue(signOut.exists, "The guest-mode menu should still offer Sign Out")

        let guestSwitchAccount = self.openSubmenu("Switch Account")
        let accountRow = self.menuItem("Test User", identifier: TestAccessibilityID.AccountSwitcher.accountRow(index: 0), in: guestSwitchAccount)
        guard self.waitForHittable(accountRow) else { return }
        accountRow.click()

        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Test User"), "the avatar names Test User again"),
            "Picking the account should leave guest mode"
        )
    }

    // MARK: - Sign Out

    /// Verifies the menu offers Sign Out while signed in, without clicking it.
    func testAccountMenuOffersSignOut() {
        self.launchWithMockAccounts(accountCount: 2)

        guard self.openAccountMenu() else { return }

        let signOut = self.menuItem("Sign Out", identifier: TestAccessibilityID.AccountSwitcher.signOutButton)
        XCTAssertTrue(signOut.exists, "The account menu should offer Sign Out")
        XCTAssertTrue(signOut.isEnabled, "Sign Out should be enabled while not signing out")
    }

    /// Signs out from the account menu, then checks the signed-out menu.
    ///
    /// Opt-in: signing out clears the WebKit data and saved sign-in of the
    /// installed app under test, even in UI test mode, so on a Mac whose
    /// `/Applications/Specto.app` holds a real session it signs that session
    /// out. Run it with `TEST_RUNNER_SPECTO_UITEST_ALLOW_SIGN_OUT=1` in
    /// xcodebuild's environment.
    func testSigningOutFromAccountMenu() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SPECTO_UITEST_ALLOW_SIGN_OUT"] == "1",
            "Signing out clears the installed app's saved sign-in; set TEST_RUNNER_SPECTO_UITEST_ALLOW_SIGN_OUT=1 to run it"
        )

        self.launchWithMockAccounts(accountCount: 2)

        guard self.openAccountMenu() else { return }
        let signOut = self.menuItem("Sign Out", identifier: TestAccessibilityID.AccountSwitcher.signOutButton)
        guard self.waitForHittable(signOut) else { return }
        signOut.click()

        // The window signs out at once; removing the saved sign-in follows,
        // and a failure there offers Retry in an alert.
        let loggedOutState = self.accountMenuButton(TestAccessibilityID.AccountMenu.loggedOutState)
        XCTAssertTrue(loggedOutState.waitForExistence(timeout: 15), "The avatar should show the signed-out state after Sign Out")
        if self.app.staticTexts["Sign Out Incomplete"].waitForExistence(timeout: 3) {
            self.app.buttons["OK"].firstMatch.click()
        }

        guard self.openAccountMenu(TestAccessibilityID.AccountMenu.loggedOutState) else { return }
        XCTAssertTrue(self.menuItem("Sign In").exists, "The signed-out menu should offer Sign In")
    }

    // MARK: - Accessibility

    /// Verifies the avatar's accessibility label names the account.
    func testAccountMenuButtonNamesTheAccount() {
        self.launchWithMockAccounts(accountCount: 2)

        let avatar = self.accountMenuButton()
        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Test User"), timeout: 30, "the avatar names Test User"),
            "The avatar's accessibility label should name the current account"
        )
    }

    /// Verifies the avatar is enabled when several accounts are available.
    func testAccountMenuButtonIsEnabledWithMultipleAccounts() {
        self.launchWithMockAccounts(accountCount: 2)

        let avatar = self.accountMenuButton()
        guard avatar.waitForExistence(timeout: 30) else {
            XCTFail("The account avatar should exist")
            return
        }

        XCTAssertTrue(avatar.isEnabled, "The account avatar should be enabled")
    }

    // MARK: - Error Handling

    /// Verifies a failed account switch keeps the current account.
    func testAccountSwitchFailureKeepsCurrentAccount() {
        // Launch with mock that will fail on account switch
        self.app.launchEnvironment["MOCK_ACCOUNT_SWITCH_FAIL"] = "true"
        self.launchWithMockAccounts(accountCount: 2)

        let avatar = self.accountMenuButton()
        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Test User"), timeout: 30, "the avatar names Test User"),
            "The avatar should name the current account before switching"
        )

        self.selectAccount(index: 1, named: "Brand Account 1")

        // Wait a moment for error handling to occur
        Thread.sleep(forTimeInterval: 1)

        XCTAssertTrue(
            self.waitFor(avatar, toMatch: self.labelContains("Test User"), "the avatar still names Test User"),
            "A failed switch should keep the current account"
        )
    }

    // MARK: - Helpers

    /// Matches an element that exists and whose accessibility label contains `text`.
    private func labelContains(_ text: String) -> NSPredicate {
        NSPredicate(format: "exists == true AND label CONTAINS %@", text)
    }

    /// Picks an account in the account menu's Switch Account submenu.
    private func selectAccount(index: Int, named name: String, file: StaticString = #file, line: UInt = #line) {
        guard self.openAccountMenu(file: file, line: line) else { return }
        let switchAccount = self.openSubmenu("Switch Account", file: file, line: line)
        let row = self.menuItem(name, identifier: TestAccessibilityID.AccountSwitcher.accountRow(index: index), in: switchAccount)
        if self.waitForHittable(row, file: file, line: line) {
            row.click()
        }
    }

    // MARK: - Launch Helpers

    /// Launches the app with mock accounts for testing.
    /// - Parameters:
    ///   - accountCount: Number of mock accounts to create (default: 2)
    ///   - includeBrandAccount: Whether to include a brand account in the mock data
    private func launchWithMockAccounts(accountCount: Int = 2, includeBrandAccount: Bool = true) {
        var accounts: [[String: Any]] = []

        // Primary account
        accounts.append([
            "id": "primary",
            "name": "Test User",
            "handle": "@testuser",
            "brandId": NSNull(),
            "thumbnailURL": "https://example.com/avatar.jpg",
            "isSelected": true,
        ])

        // Additional accounts
        for i in 1 ..< accountCount {
            let isBrand = includeBrandAccount && i == 1
            accounts.append([
                "id": isBrand ? "brand-\(i)" : "account-\(i)",
                "name": isBrand ? "Brand Account \(i)" : "Account \(i)",
                "handle": isBrand ? "@brand\(i)" : "@account\(i)",
                "brandId": isBrand ? "123456789012345678901" : NSNull(),
                "thumbnailURL": "https://example.com/avatar\(i).jpg",
                "isSelected": false,
            ])
        }

        if let jsonData = try? JSONSerialization.data(withJSONObject: accounts),
           let jsonString = String(data: jsonData, encoding: .utf8)
        {
            self.app.launchEnvironment["MOCK_ACCOUNTS"] = jsonString
        }

        // The selected account is saved; start every test on the primary one.
        self.setLaunchArgument("-selectedBrandId", "primary")
        self.app.launch()
    }
}
