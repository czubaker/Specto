import Foundation
import Testing
@testable import Specto

// MARK: - AccountMenuContentTests

/// What the toolbar's account menu offers in each state: it took over the
/// sidebar footer's account switching and the customizable toolbar's buttons.
@Suite("AccountMenuContent", .tags(.model))
struct AccountMenuContentTests {
    private static let primary = UserAccount(
        id: "primary", name: "Test User", handle: "@testuser", brandId: nil, thumbnailURL: nil, isSelected: true
    )
    private static let brand = UserAccount(
        id: "brand1", name: "Brand Account", handle: nil, brandId: "brand1", thumbnailURL: nil, isSelected: false
    )

    private static func actions(_ state: AccountMenuState) -> [AccountMenuAction] {
        AccountMenuContent.entries(for: state).flatMap(\.actions)
    }

    private struct ToggleItem {
        let action: AccountMenuAction
        let isOn: Bool
        let isEnabled: Bool
    }

    private static func toggles(in entries: [AccountMenuEntry]) -> [ToggleItem] {
        entries.flatMap { entry -> [ToggleItem] in
            switch entry {
            case let .submenu(_, _, _, children): self.toggles(in: children)
            case let .toggle(action, _, _, isOn, isEnabled, _): [ToggleItem(action: action, isOn: isOn, isEnabled: isEnabled)]
            default: []
            }
        }
    }

    private static func isOn(_ action: AccountMenuAction, in state: AccountMenuState) -> Bool? {
        self.toggles(in: AccountMenuContent.entries(for: state)).first { $0.action == action }?.isOn
    }

    private static func isEnabled(_ action: AccountMenuAction, in entries: [AccountMenuEntry]) -> Bool? {
        for entry in entries {
            switch entry {
            case let .submenu(_, _, _, children):
                if let isEnabled = self.isEnabled(action, in: children) {
                    return isEnabled
                }
            case let .button(buttonAction, _, _, isEnabled, _) where buttonAction == action:
                return isEnabled
            case let .toggle(toggleAction, _, _, _, isEnabled, _) where toggleAction == action:
                return isEnabled
            default:
                continue
            }
        }
        return nil
    }

    private static let savedProfile = AccountMenuState.Profile(id: "profile-2", title: "Second", subtitle: "s•••@example.com")

    @Test("Other Google accounts saved here switch from the menu; Add Google Account… stops at the limit")
    func savedProfiles() {
        var state = AccountMenuState(
            account: .personal(current: Self.primary, isLoading: false, failedToLoad: false),
            accounts: [Self.primary],
            otherProfiles: [Self.savedProfile],
            canAddProfile: true
        )
        #expect(Self.isOn(.switchProfile(id: "profile-2"), in: state) == false)
        #expect(Self.isEnabled(.switchProfile(id: "profile-2"), in: AccountMenuContent.entries(for: state)) == true)
        #expect(Self.isEnabled(.addProfile, in: AccountMenuContent.entries(for: state)) == true)

        state.canAddProfile = false
        #expect(Self.isEnabled(.addProfile, in: AccountMenuContent.entries(for: state)) == false)

        state.canAddProfile = true
        state.isSwitchingProfiles = true
        let switching = AccountMenuContent.entries(for: state)
        #expect(Self.isEnabled(.addProfile, in: switching) == false)
        #expect(Self.isEnabled(.switchProfile(id: "profile-2"), in: switching) == false)
        #expect(Self.isEnabled(.guestMode, in: switching) == false)
        #expect(Self.isEnabled(.signOut, in: switching) == false)
    }

    @Test("Signed out, accounts saved here are still a click away")
    func signedOutWithSavedProfiles() {
        let state = AccountMenuState(account: .signedOut, otherProfiles: [Self.savedProfile])
        let actions = Self.actions(state)
        #expect(actions.contains(.switchProfile(id: "profile-2")))
        #expect(actions.contains(.signIn))
        #expect(!actions.contains(.addProfile))
        #expect(!actions.contains(.signOut))
        #expect(Self.isOn(.guestMode, in: state) == true)
    }

    @Test("Signed in, it switches between every account and guest mode, and signs out")
    func signedIn() {
        let state = AccountMenuState(
            account: .personal(current: Self.primary, isLoading: false, failedToLoad: false),
            accounts: [Self.primary, Self.brand]
        )
        let actions = Self.actions(state)
        #expect(actions.contains(.switchAccount(id: "primary")))
        #expect(actions.contains(.switchAccount(id: "brand1")))
        #expect(actions.contains(.guestMode))
        #expect(actions.contains(.signOut))
        #expect(!actions.contains(.signIn))
        #expect(Self.isOn(.switchAccount(id: "primary"), in: state) == true)
        #expect(Self.isOn(.switchAccount(id: "brand1"), in: state) == false)
        #expect(Self.isOn(.guestMode, in: state) == false)

        guard case let .header(title, subtitle) = AccountMenuContent.entries(for: state).first else {
            Issue.record("The account comes first")
            return
        }
        #expect(title == "Test User" && subtitle == "@testuser")
    }

    @Test("In guest mode, Guest Mode is checked and the accounts stay available")
    func guestMode() {
        let state = AccountMenuState(account: .guest, accounts: [Self.primary])
        #expect(Self.isOn(.guestMode, in: state) == true)
        #expect(Self.isOn(.switchAccount(id: "primary"), in: state) == false)
        #expect(Self.actions(state).contains(.signOut))
        #expect(Self.actions(state).contains(.moveLibrary))
    }

    @Test("Move Library is offered with a Google account too, and waits while an account switches")
    func moveLibraryWithAnAccount() {
        let state = AccountMenuState(account: .personal(current: Self.primary, isLoading: false, failedToLoad: false), accounts: [Self.primary])
        let actions = Self.actions(state)
        #expect(actions.firstIndex(of: .moveLibrary).map { $0 < (actions.firstIndex(of: .signOut) ?? 0) } == true)

        let switching = AccountMenuState(account: .guest, isSwitchingProfiles: true)
        #expect(Self.isEnabled(.moveLibrary, in: AccountMenuContent.entries(for: switching)) == false)
    }

    @Test("Signed out, the account part is Sign In, then Move Library")
    func signedOut() {
        let actions = Self.actions(AccountMenuState(account: .signedOut))
        #expect(Array(actions.prefix(2)) == [.signIn, .moveLibrary])
        #expect(!actions.contains(.signOut))
        #expect(!actions.contains(.guestMode))
        #expect(actions.contains(.settings))
    }

    @Test("Accounts that failed to load can be fetched again; while loading, switching waits")
    func loadingAndFailure() {
        let failed = AccountMenuState(account: .personal(current: nil, isLoading: false, failedToLoad: true))
        #expect(Self.actions(failed).first == .retryAccounts)

        let loading = AccountMenuState(
            account: .personal(current: nil, isLoading: true, failedToLoad: false),
            accounts: [Self.primary],
            isSwitchingAccounts: true,
            isSigningOut: true
        )
        let toggles = Self.toggles(in: AccountMenuContent.entries(for: loading))
        #expect(toggles.first { $0.action == .switchAccount(id: "primary") }?.isEnabled == false)
        let signOutEnabled = AccountMenuContent.entries(for: loading).contains { entry in
            if case let .button(.signOut, _, _, isEnabled, _) = entry {
                return isEnabled
            }
            return false
        }
        #expect(!signOutEnabled)
    }

    @Test("Both have Refresh; YouTube has grid zoom and Customize Watch Page; YouTube Music has Command Bar and New Playlist")
    func sourceCommands() {
        let youtube = Self.actions(AccountMenuState(account: .signedOut, source: .video, canZoomIn: true))
        #expect(youtube.contains(.refresh) && youtube.contains(.zoomIn) && youtube.contains(.zoomOut))
        #expect(youtube.contains(.customizeWatchPage) && youtube.contains(.customizePlayerBar))
        #expect(!youtube.contains(.commandBar) && !youtube.contains(.newPlaylist))

        let music = Self.actions(AccountMenuState(
            account: .personal(current: Self.primary, isLoading: false, failedToLoad: false),
            source: .music,
            supportsCommandBar: true,
            canCreatePlaylist: true
        ))
        #expect(music.contains(.commandBar) && music.contains(.newPlaylist))
        #expect(music.contains(.refresh) && !music.contains(.customizeWatchPage))

        // Without Apple Intelligence or an account, those two stay out.
        let plainMusic = Self.actions(AccountMenuState(account: .signedOut, source: .music))
        #expect(!plainMusic.contains(.commandBar) && !plainMusic.contains(.newPlaylist))
    }

    @Test("Refresh dims on a page without a refresh of its own")
    func refreshFollowsThePage() {
        func refreshIsEnabled(_ state: AccountMenuState) -> Bool? {
            AccountMenuContent.entries(for: state).lazy.compactMap { entry -> Bool? in
                if case let .button(.refresh, _, _, isEnabled, _) = entry {
                    return isEnabled
                }
                return nil
            }.first
        }
        #expect(refreshIsEnabled(AccountMenuState(account: .signedOut, source: .music)) == true)
        #expect(refreshIsEnabled(AccountMenuState(account: .signedOut, source: .music, canRefresh: false)) == false)
        #expect(refreshIsEnabled(AccountMenuState(account: .signedOut, source: .video)) == true)
    }

    @Test("The menu leaves switching sources to the toolbar's button")
    func noSourceSwitch() {
        let titles = AccountMenuContent.entries(for: AccountMenuState(account: .signedOut, source: .music))
            .compactMap { entry -> String? in
                if case let .button(_, title, _, _, _) = entry {
                    return title
                }
                return nil
            }
        #expect(!titles.contains(AppSourceSwitch.title(switchingTo: .video)))
    }

    @Test("Tabs in Bar lists every tab, checked when shown, the last one locked on")
    func tabsInBar() {
        let state = AccountMenuState(
            account: .signedOut,
            tabs: [
                AccountMenuState.Tab(id: "Home", title: "Home", isVisible: true, canHide: false),
                AccountMenuState.Tab(id: "Explore", title: "Explore", isVisible: false, canHide: false),
            ]
        )
        let toggles = Self.toggles(in: AccountMenuContent.entries(for: state))
        let home = toggles.first { $0.action == .toggleTab(id: "Home") }
        let explore = toggles.first { $0.action == .toggleTab(id: "Explore") }
        #expect(home?.isOn == true && home?.isEnabled == false)
        #expect(explore?.isOn == false && explore?.isEnabled == true)
        #expect(Self.actions(state).contains(.customizeTabs))
    }

    @Test("Tabs switched off in the bar open from the menu, checked when on screen")
    func hiddenTabsOpenFromTheMenu() {
        let state = AccountMenuState(
            account: .signedOut,
            tabs: [
                AccountMenuState.Tab(id: "Home", title: "Home", isVisible: true, canHide: true),
                AccountMenuState.Tab(id: "Explore", title: "Explore", isVisible: false, canHide: true, isSelected: true),
                AccountMenuState.Tab(id: "Shorts", title: "Shorts", isVisible: false, canHide: true),
            ]
        )
        let entries = AccountMenuContent.entries(for: state)
        let topLevel = Self.toggles(in: entries.filter {
            if case .submenu = $0 {
                return false
            }
            return true
        })
        #expect(topLevel.contains { $0.action == .openTab(id: "Explore") && $0.isOn })
        #expect(topLevel.contains { $0.action == .openTab(id: "Shorts") && !$0.isOn })
        #expect(!Self.actions(state).contains(.openTab(id: "Home")))
    }

    @Test("Find Lyrics follows the watch page's lookup")
    func findLyrics() {
        var state = AccountMenuState(account: .signedOut, source: .video)
        #expect(!Self.actions(state).contains(.findLyrics))

        state.lyrics = .canFind
        #expect(Self.actions(state).contains(.findLyrics))
        #expect(!Self.actions(state).contains(.searchLyricsAgain))

        state.lyrics = .canSearchAgain
        #expect(Self.actions(state).contains(.findLyrics))
        #expect(Self.actions(state).contains(.searchLyricsAgain))

        state.source = .music
        #expect(!Self.actions(state).contains(.findLyrics))
    }

    @Test("Appearance checks the current choice")
    func appearance() {
        let state = AccountMenuState(account: .signedOut, appearance: .dark)
        #expect(Self.isOn(.appearance(.dark), in: state) == true)
        #expect(Self.isOn(.appearance(.system), in: state) == false)
    }
}
