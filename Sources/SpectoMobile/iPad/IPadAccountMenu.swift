import SwiftUI

// MARK: - IPadAccountMenu

/// The Mac's account menu (`AccountMenuContent`) as a window with the Mac's player bar offers it.
/// The iPad has no Guest library, one Google account and no Move Library, and doesn't follow
/// Customize Watch Page. Everything else is the Mac's.
enum IPadAccountMenu {
    /// `entries` without what the iPad leaves out, and without the dividers that leaves at an end
    /// or doubled.
    static func offered(_ entries: [AccountMenuEntry]) -> [AccountMenuEntry] {
        let kept = entries.compactMap { entry -> AccountMenuEntry? in
            switch entry {
            case let .button(action, _, _, _, _), let .toggle(action, _, _, _, _, _):
                return Self.isOffered(action) ? entry : nil
            case let .submenu(id, title, systemImage, children):
                let offered = Self.offered(children)
                return offered.isEmpty ? nil : .submenu(id: id, title: title, systemImage: systemImage, entries: offered)
            case let .header(title, subtitle):
                // Signed out, the Mac's menu is headed by its Guest and "Library on this Mac":
                // the iPad has neither, and its menu starts at Sign In.
                let isGuestHeader = title == String(localized: "Guest") && subtitle == String(localized: "Library on this Mac")
                return isGuestHeader ? nil : entry
            case .divider:
                return entry
            }
        }
        var result: [AccountMenuEntry] = []
        for entry in kept {
            if case .divider = entry {
                guard let last = result.last else { continue }
                if case .divider = last {
                    continue
                }
            }
            result.append(entry)
        }
        if case .divider? = result.last {
            result.removeLast()
        }
        return result
    }

    private static func isOffered(_ action: AccountMenuAction) -> Bool {
        switch action {
        case .guestMode, .addProfile, .switchProfile, .moveLibrary, .customizeWatchPage:
            false
        case .signIn, .retryAccounts, .switchAccount, .signOut, .settings, .toggleTab, .openTab, .customizeTabs,
             .appearance, .refresh, .zoomIn, .zoomOut, .commandBar, .newPlaylist, .customizePlayerBar, .findLyrics,
             .searchLyricsAgain:
            true
        }
    }
}

// MARK: - IPadAccountMenuButton

/// The account picture of a window with the Mac's player bar: it opens the Mac's account menu,
/// as the Mac's toolbar does. Signed out, the menu has Sign In and what needs no account
/// (Settings, Tabs in Bar, Appearance, Zoom, Customize), under a person in place of the picture.
struct IPadAccountMenuButton: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService
    @Environment(AppRouter.self) private var router
    @State private var settings = SettingsManager.shared
    /// Shared by the menu over the tabs and the one over the video's page, which goes away while
    /// the switch or the sign-out it started runs (`IPadAccountActivity`).
    @State private var activity = IPadAccountActivity.shared

    var body: some View {
        Menu {
            AccountMenuItems(state: self.state, perform: self.perform)
        } label: {
            // The picture as the bar's other round buttons have it (`AccountBarButton`).
            Group {
                if self.authService.hasPersonalAccount {
                    ChannelAvatar(url: self.accountService.currentAccount?.thumbnailURL, size: BarControl.height)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .barControlGlass(isRound: true)
        }
        .menuIndicator(.hidden)
        // A plain button, as the bar's other round buttons are: in the toolbar a menu pads
        // its label, which stood the picture 18 points off Search's 8 and 24 from the
        // window's edge (seen on the iPad, 2026-12-14).
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel(self.accessibilityLabel)
    }

    /// The account's name and handle, as the Mac's account button reads them.
    private var accessibilityLabel: String {
        guard self.authService.hasPersonalAccount else { return String(localized: "Account") }
        guard let current = self.accountService.currentAccount else { return String(localized: "Loading account") }
        return [current.name, current.handle].compactMap(\.self).joined(separator: ", ")
    }

    private var source: AppSource {
        self.settings.showsMusic ? .music : .video
    }

    /// What the menu shows, as the Mac's main window works it out (`MainWindow.accountMenuState`).
    private var state: AccountMenuState {
        AccountMenuState(
            account: self.authService.hasPersonalAccount
                ? .personal(
                    current: self.accountService.currentAccount,
                    isLoading: self.accountService.isLoading,
                    failedToLoad: self.accountService.lastError != nil
                )
                : .signedOut,
            accounts: self.accountService.accounts,
            isSwitchingAccounts: self.accountService.isLoading || self.activity.isSwitchingAccount,
            isSigningOut: self.activity.isSigningOut,
            source: self.source,
            tabs: self.tabs,
            appearance: self.settings.appearance,
            canZoomIn: IPadGridZoom.shared.canZoomIn(router: self.router),
            canZoomOut: IPadGridZoom.shared.canZoomOut(router: self.router),
            // Only where a page that refreshes is on screen, as the Mac's menu has it.
            canRefresh: PageRefreshRequests.shared.pagesOnScreen > 0,
            lyrics: self.lyrics
        )
    }

    /// Find Lyrics, over the page of a video that can have them: the page's own Lyrics, which
    /// looks them up as it opens (`WatchActions`).
    private var lyrics: AccountMenuState.Lyrics? {
        guard !self.settings.showsMusic, self.router.isWatchPagePresented,
              let video = self.router.watchedVideo, !video.isLive,
              self.services.player.currentVideo?.videoId == video.videoId,
              PlayerPageChoice.shared.page(for: video.videoId) == .video
        else { return nil }
        return .canFind
    }

    /// The source's tabs for Tabs in Bar, in the user's order; the last one shown stays.
    private var tabs: [AccountMenuState.Tab] {
        if self.settings.showsMusic {
            let layout = self.settings.musicTabs
            let shownCount = layout.order.count(where: { layout.isVisible($0) })
            return layout.order.map { tab in
                AccountMenuState.Tab(
                    id: tab.id,
                    title: tab.displayName,
                    isVisible: layout.isVisible(tab),
                    canHide: layout.canHide(tab) && shownCount > 1,
                    isSelected: self.router.selectedTab == AppTab(music: tab)
                )
            }
        }
        let layout = self.settings.youtubeTabs
        return layout.order.map { tab in
            AccountMenuState.Tab(
                id: tab.id,
                title: tab.displayName,
                isVisible: layout.isVisible(tab),
                canHide: layout.canHide(tab),
                isSelected: self.router.selectedTab == AppTab(youtube: tab)
            )
        }
    }

    private func perform(_ action: AccountMenuAction) {
        switch action {
        case .signIn:
            self.authService.startLogin()
        case .retryAccounts:
            Task {
                self.accountService.clearError()
                await self.accountService.fetchAccounts()
            }
        case let .switchAccount(id):
            self.switchAccount(id: id)
        case .signOut:
            self.signOut()
        case .settings:
            self.router.open(.settings)
        case let .toggleTab(id):
            self.toggleTab(id: id)
        case let .openTab(id):
            // Every tab is the tab view's in a wide window, the hidden ones too (`IPadWindowTabs`).
            // From the video's page, as the tab bar does: the page goes into the player bar.
            self.router.minimizeWatchPage()
            if self.settings.showsMusic {
                if let tab = NavigationItem.tab(id: id) {
                    self.router.select(AppTab(music: tab))
                }
            } else if let tab = YouTubeNavigationItem.tab(id: id) {
                self.router.select(AppTab(youtube: tab))
            }
        case .customizeTabs:
            PlayerBarCustomization.shared.present(for: self.source, page: .tabs)
        case let .appearance(appearance):
            self.settings.appearance = appearance
        case .refresh, .zoomIn, .zoomOut, .findLyrics, .searchLyricsAgain:
            Self.performPageAction(action)
        case .customizePlayerBar:
            // The iPad's bar is YouTube's (`IPadPlayerBar`).
            PlayerBarCustomization.shared.present(for: .video)
        case .guestMode, .addProfile, .switchProfile, .moveLibrary, .customizeWatchPage,
             .commandBar, .newPlaylist:
            // Not offered on the iPad (`IPadAccountMenu`), or off in its state.
            break
        }
    }

    /// Refresh, the grid zoom and Find Lyrics, for the page on screen.
    private static func performPageAction(_ action: AccountMenuAction) {
        switch action {
        case .zoomIn:
            YouTubeGridZoom.zoomIn()
        case .zoomOut:
            YouTubeGridZoom.zoomOut()
        case .findLyrics, .searchLyricsAgain:
            IPadLyricsRequests.shared.count += 1
        default:
            PageRefreshRequests.shared.request()
        }
    }

    /// As Settings switches accounts: the player and the pages follow the new account.
    private func switchAccount(id: String) {
        guard let account = self.accountService.accounts.first(where: { $0.id == id }),
              account.id != self.accountService.currentAccount?.id,
              !self.activity.isSwitchingAccount
        else { return }
        let activity = self.activity
        activity.isSwitchingAccount = true
        Task {
            defer { activity.isSwitchingAccount = false }
            // From the video's page, the page goes first, as a tab tapped there takes it away.
            await self.router.putAwayWatchPage()
            do {
                try await self.accountService.switchAccount(to: account)
                self.services.player.reloadCurrentVideoForIdentitySwitch()
                self.services.resetForAccountChange()
            } catch {
                YouTubeVideoActions.shared.showToast(
                    message: String(localized: "Failed to switch account. Please try again."),
                    isError: true
                )
            }
        }
    }

    /// As Settings signs out, and as the Mac's menu does: at once, with an alert if the saved
    /// sign-in couldn't be removed. The alert is the window's (`iPadSignOutFailureAlert`): this
    /// menu goes as the account does, before the sign-out has finished.
    private func signOut() {
        guard !self.activity.isSigningOut else { return }
        let activity = self.activity
        activity.isSigningOut = true
        Task {
            defer { activity.isSigningOut = false }
            await self.router.putAwayWatchPage()
            if await !self.authService.signOut() {
                IPadSignOutFailure.shared.isPresented = true
            }
        }
    }

    /// Shows or hides a tab of the source on screen; the last one stays (`TabBarLayout`).
    private func toggleTab(id: String) {
        if self.settings.showsMusic {
            guard let tab = NavigationItem.tab(id: id) else { return }
            self.settings.musicTabs.setVisible(!self.settings.musicTabs.isVisible(tab), for: tab)
        } else {
            guard let tab = YouTubeNavigationItem.tab(id: id) else { return }
            self.settings.youtubeTabs.setVisible(!self.settings.youtubeTabs.isVisible(tab), for: tab)
        }
    }
}

// MARK: - IPadLyricsRequests

/// The account menu's Find Lyrics, for the video's page to answer by opening its Lyrics
/// (`WatchActions`).
@MainActor
@Observable
final class IPadLyricsRequests {
    static let shared = IPadLyricsRequests()

    var count = 0
}

// MARK: - IPadAccountActivity

/// A switch of account or a sign-out the account menu started and that is still running, which
/// every account menu shows and waits for: the one over the video's page goes before it ends.
@MainActor
@Observable
final class IPadAccountActivity {
    static let shared = IPadAccountActivity()

    var isSwitchingAccount = false
    var isSigningOut = false
}

// MARK: - IPadSignOutFailure

/// Whether the account menu's Sign Out left the saved sign-in behind, for the window's alert.
@MainActor
@Observable
final class IPadSignOutFailure {
    static let shared = IPadSignOutFailure()

    var isPresented = false
}

extension View {
    /// The account menu's "Sign Out Incomplete", as Settings shows it, on the window.
    func iPadSignOutFailureAlert() -> some View {
        self.modifier(IPadSignOutFailureAlert())
    }
}

// MARK: - IPadSignOutFailureAlert

private struct IPadSignOutFailureAlert: ViewModifier {
    @State private var failure = IPadSignOutFailure.shared

    func body(content: Content) -> some View {
        content.alert(String(localized: "Sign Out Incomplete"), isPresented: self.$failure.isPresented) {
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text(
                "Specto could not remove saved sign-in data. Try signing out again before quitting.",
                comment: "Sign-out durable storage failure message"
            )
        }
    }
}

// MARK: - IPadRefreshCheck

#if DEBUG
    /// `-SpectoRefreshCheck <seconds>`: the account menu's Refresh, without a tap, in a wide
    /// window: on the source's home, on a page pushed over it, and under the Customize sheet,
    /// that long apart. Each page that refreshes logs it (`RefreshableScrollView`).
    @MainActor
    enum IPadRefreshCheck {
        static func runIfAsked(router: AppRouter) async {
            let seconds = UserDefaults.standard.double(forKey: "SpectoRefreshCheck")
            guard seconds > 0 else { return }
            let showsMusic = SettingsManager.shared.showsMusic
            let home: AppTab = showsMusic ? .musicHome : .home
            let page: MobileRoute = showsMusic ? .musicBrowse(.newReleases) : .explore
            do {
                try await Task.sleep(for: .seconds(seconds))
                guard PlayerBarPlace.shared.hasPlayerBar else {
                    DiagnosticsLogger.ui.info("Test run: no refresh check, the window has no player bar")
                    return
                }
                router.selectedTab = home
                try await Task.sleep(for: .seconds(seconds))
                Self.request("on the home")
                try await Task.sleep(for: .seconds(seconds))
                router.open(page)
                try await Task.sleep(for: .seconds(seconds))
                Self.request("on a page pushed over the home")
                try await Task.sleep(for: .seconds(seconds))
                router.popToRoot(home)
                PlayerBarCustomization.shared.present(for: .video, page: .tabs)
                try await Task.sleep(for: .seconds(seconds))
                Self.request("under the Customize sheet")
                try await Task.sleep(for: .seconds(seconds))
                PlayerBarCustomization.shared.isPresented = false
                DiagnosticsLogger.ui.info("Test run: refresh check done")
            } catch {
                return
            }
        }

        private static func request(_ place: String) {
            let before = PageRefreshRequests.shared.count
            PageRefreshRequests.shared.request()
            let sent = PageRefreshRequests.shared.count != before
            DiagnosticsLogger.ui.info("Test run: Refresh \(place, privacy: .public): \(sent ? "sent" : "not sent, the pages are covered", privacy: .public)")
        }
    }
#endif
