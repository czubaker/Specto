import SwiftUI

// MARK: - IPadWindowTabs

/// The Mac's tabs, in a window with the Mac's player bar (`PlayerBarPlace`): the source's tabs in
/// the Mac's order, from the same settings (`TabBarLayout`). They are the tab view's tabs, with
/// the system's tab bar hidden. The Mac's tab bar in the middle of every page's bar picks the ones
/// it shows (`IPadMacTabBar`); the account menu opens the ones it hides, as on the Mac
/// (`IPadAccountMenuButton`); and the Mac's Search button opens Search.
@MainActor
enum IPadWindowTabs {
    struct Item: Identifiable {
        let tab: AppTab
        let title: String
        let systemImage: String

        var id: AppTab {
            self.tab
        }
    }

    /// The tabs before Search, for YouTube Music or for YouTube: the ones the bar shows, in its
    /// order, then the hidden ones, so the first is the bar's first, where a tab that goes gives
    /// way to (`AppRouter.show(tabs:)`). Never empty.
    static func items(showsMusic: Bool) -> [Item] {
        let settings = SettingsManager.shared
        if showsMusic {
            let layout = settings.musicTabs
            let tabs = layout.visibleTabs + layout.order.filter { !layout.isVisible($0) }
            return tabs.map { item in
                Item(tab: AppTab(music: item), title: item.displayName, systemImage: item.icon)
            }
        }
        let layout = settings.youtubeTabs
        let tabs = layout.visibleTabs + layout.order.filter { !layout.isVisible($0) }
        return tabs.map { item in
            Item(tab: AppTab(youtube: item), title: item.displayName, systemImage: item.icon)
        }
    }
}

extension AppTab {
    /// The tab for one of the Mac's YouTube Music tabs. Home and Library are the iPad's own two.
    init(music item: NavigationItem) {
        switch item {
        case .home: self = .musicHome
        case .library: self = .musicLibrary
        case .search: self = .musicSearch
        default: self = .music(item)
        }
    }

    /// The tab for one of the Mac's YouTube tabs: the places the iPad's tab bar can already hold
    /// (`DockItem`), so a tab on screen stays when the window narrows to the iPad's own tabs.
    init(youtube item: YouTubeNavigationItem) {
        switch item {
        case .home: self = .home
        case .search: self = .search
        case .subscriptions: self = .dock(.subscriptions)
        case .watchLater: self = .dock(.watchLater)
        case .likedVideos: self = .dock(.likedVideos)
        case .playlists: self = .dock(.playlists)
        case .history: self = .dock(.history)
        case .explore: self = .dock(.explore)
        case .shorts: self = .dock(.shorts)
        }
    }
}

// MARK: - IPadWindowTabScreen

/// The first screen of one of the Mac's tabs.
struct IPadWindowTabScreen: View {
    let tab: AppTab

    var body: some View {
        switch self.tab {
        case .home:
            HomeScreen()
        case let .dock(item):
            DockItemScreen(item: item)
        case .search:
            SearchScreen()
        case .musicHome, .music(.home):
            MusicHomeScreen()
        case .musicLibrary, .music(.library):
            MusicLibraryScreen()
        case .musicSearch, .music(.search):
            MusicSearchScreen()
        case .music(.explore):
            MusicSectionsScreen(page: .explore)
        case .music(.charts):
            MusicSectionsScreen(page: .charts)
        case .music(.newReleases):
            MusicSectionsScreen(page: .newReleases)
        case .music(.moodsAndGenres):
            MusicSectionsScreen(page: .moodsAndGenres)
        case .music(.likedMusic):
            MusicLikedSongsScreen()
        case .music(.history):
            MusicHistoryScreen()
        case .music(.podcasts):
            PodcastsScreen()
        }
    }
}

// MARK: - The Window's Toolbar

extension View {
    /// In a window with the Mac's player bar, the Mac's toolbar items at the trailing end of
    /// this page's bar: the bell, the switch to the other source and the account, on every page,
    /// pushed ones too. The pages' own switch, bell and account picture step aside there
    /// (`ModeToolbarItem`, `NotificationsToolbarItem`, `AccountToolbarItem`).
    func iPadWindowToolbar() -> some View {
        self.modifier(IPadWindowToolbarModifier())
    }

    /// Keeps the bell's inbox up to date for the whole window, once, while a window with the
    /// Mac's player bar shows YouTube with an account (`IPadNotificationsInbox`).
    func iPadNotificationsPolling() -> some View {
        self.modifier(IPadNotificationsPolling())
    }

    /// Tells the Mac's tab bar the window's width, on an iPad (`IPadWindowWidth`).
    func iPadWindowWidthTracking() -> some View {
        self.modifier(IPadWindowWidthTracking())
    }
}

// MARK: - IPadWindowToolbarModifier

private struct IPadWindowToolbarModifier: ViewModifier {
    @State private var playerBarPlace = PlayerBarPlace.shared

    func body(content: Content) -> some View {
        // An iPhone's pages keep their bars as they are.
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.toolbar {
                if self.playerBarPlace.hasPlayerBar {
                    IPadWindowToolbarItems()
                }
            }
            // The Mac's tab bar takes the system's place (`IPadMacTabBar`).
            .toolbarVisibility(self.playerBarPlace.hasPlayerBar ? .hidden : .automatic, for: .tabBar)
        } else {
            content
        }
    }
}

// MARK: - IPadWindowToolbarItems

/// As the Mac's toolbar has them: its tab bar in the middle, then at the end the bell, which only
/// YouTube has, Search, the other source and the account.
private struct IPadWindowToolbarItems: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            IPadMacTabBar()
        }
        // The bar draws the round buttons' glass itself (`toolbarItemBackground`).
        .sharedBackgroundVisibility(.hidden)
        // One item, so the buttons stand as close as the Mac's and apart from the tabs: as items
        // of their own the toolbar set them 20 points apart, as far as from the tabs, and the
        // two ends read as one row (seen on the iPad, 2026-12-14).
        ToolbarItem(placement: .topBarTrailing) {
            IPadWindowTrailingButtons()
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

// MARK: - IPadWindowTrailingButtons

/// The bell, Search, the other source and the account, each a circle of its own glass, as close
/// together as the Mac's toolbar sets them (`ToolbarSpacer(.fixed)`).
private struct IPadWindowTrailingButtons: View {
    @Environment(AuthService.self) private var authService
    @State private var settings = SettingsManager.shared

    /// Between two of the buttons: the Mac's 8 points.
    static let spacing: CGFloat = 8

    var body: some View {
        HStack(spacing: Self.spacing) {
            if !self.settings.showsMusic, self.authService.hasPersonalAccount {
                // At the height of the account picture beside it (`BarControl`).
                IPadNotificationsBell()
            }
            IPadSearchButton()
            IPadSourceSwitch()
            IPadAccountMenuButton()
        }
    }
}

// MARK: - IPadMacTabBar

/// The Mac's toolbar tab bar, as tall as the round buttons beside it, and as wide as the Mac lets
/// it be: the window's width less the wider of the bar's two ends, on both sides. Tabs that don't
/// fit go into its More menu, as on the Mac.
private struct IPadMacTabBar: View {
    @Environment(AppRouter.self) private var router
    @Environment(AuthService.self) private var authService
    @State private var settings = SettingsManager.shared
    @State private var window = IPadWindowWidth.shared

    private var maxWidth: CGFloat {
        // Measured on the iPad (2026-12-13): the last of the bar's 44-point buttons stands 14
        // points from the window's edge, and the toolbar leaves 20 between its items. Back leads;
        // the bell, Search, the source and the account end, in one item (`IPadWindowTrailingButtons`).
        let edge: CGFloat = 14
        let itemGap: CGFloat = 20
        let trailingButtons: CGFloat = !self.settings.showsMusic && self.authService.hasPersonalAccount ? 4 : 3
        let leading = edge + BarControl.height
        let buttons = trailingButtons * BarControl.height + (trailingButtons - 1) * IPadWindowTrailingButtons.spacing
        // The toolbar's gap kept between the tabs and the buttons, so the two stay two blocks at
        // any width, as on the Mac.
        let trailing = edge + buttons + itemGap
        return ToolbarTabBarLayout.maxWidth(windowWidth: self.window.width, leadingExtent: leading, trailingExtent: trailing)
    }

    var body: some View {
        if self.settings.showsMusic {
            let tabs = self.settings.musicTabs.visibleTabs
            ToolbarTabBar(
                tabs: tabs,
                selection: tabs.first { AppTab(music: $0) == self.router.selectedTab },
                maxWidth: self.maxWidth,
                accessibilityIdentifier: { "tab.\($0.id)" },
                select: { self.router.select(AppTab(music: $0)) }
            )
        } else {
            let tabs = self.settings.youtubeTabs.visibleTabs
            ToolbarTabBar(
                tabs: tabs,
                selection: tabs.first { AppTab(youtube: $0) == self.router.selectedTab },
                maxWidth: self.maxWidth,
                accessibilityIdentifier: { "tab.\($0.id)" },
                select: { self.router.select(AppTab(youtube: $0)) }
            )
        }
    }
}

// MARK: - IPadSearchButton

/// The Mac's Search button: opens Search with the keyboard in its field, tinted while Search is
/// on screen; over a page opened from Search, shows Search again; on Search, goes back to the tab
/// Search covered (`AppRouter.toggleSearch`).
private struct IPadSearchButton: View {
    @Environment(AppRouter.self) private var router
    @State private var settings = SettingsManager.shared

    var body: some View {
        let search: AppTab = self.settings.showsMusic ? .musicSearch : .search
        let isSelected = self.router.isShowingSearch(search)
        Button {
            self.router.toggleSearch(search)
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .barControlGlass(isRound: true)
        }
        .buttonStyle(.plain)
        .help(String(localized: "Search"))
        .accessibilityLabel(String(localized: "Search"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - IPadWindowWidth

/// The window's width, which the Mac's tab bar is sized by (`IPadMacTabBar`).
@MainActor
@Observable
final class IPadWindowWidth {
    static let shared = IPadWindowWidth()

    var width: CGFloat = 0
}

// MARK: - IPadWindowWidthTracking

private struct IPadWindowWidthTracking: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width
            } action: { width in
                IPadWindowWidth.shared.width = width
            }
        } else {
            content
        }
    }
}

// MARK: - IPadSourceSwitch

/// The Mac's source button: a round button showing the other source, YouTube Music's ♪ on the
/// YouTube side and YouTube's ▶ on the YouTube Music side. A tap switches to it, as the iPad's
/// own switch does (`ModeToolbarItem`).
struct IPadSourceSwitch: View {
    @Environment(AppRouter.self) private var router
    @State private var settings = SettingsManager.shared

    var body: some View {
        let target: AppSource = self.settings.showsMusic ? .video : .music
        let title = Self.title(switchingTo: target)
        Button {
            Self.switchSource(router: self.router)
        } label: {
            Image(systemName: target.icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))
                .barControlGlass(isRound: true)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    static func title(switchingTo target: AppSource) -> String {
        target == .music ? String(localized: "Switch to YouTube Music") : String(localized: "Switch to YouTube")
    }

    /// Switches to the other source, as the iPad's own switch does (`ModeToolbarItem`): this
    /// button, and View → Switch to … (⇧⌘Y).
    static func switchSource(router: AppRouter) {
        let settings = SettingsManager.shared
        let showsMusic = !settings.showsMusic
        router.minimizeWatchPage()
        WindowDissolve.over {
            settings.showsMusic = showsMusic
            // The other source's first tab, should its Home be taken out (`AppRouter.show`).
            router.selectedTab = showsMusic ? .musicHome : .home
        }
    }
}

// MARK: - IPadNotificationsInbox

/// The bell's inbox for the whole window. Every page's bell shows it, and it is asked about from
/// one place (`iPadNotificationsPolling`), so the bells on many pages don't each poll YouTube.
@MainActor
@Observable
final class IPadNotificationsInbox {
    static let shared = IPadNotificationsInbox()

    private(set) var viewModel: YouTubeNotificationsViewModel?
    /// The account the inbox was read for, as `AppServices` counts them.
    private var generation: Int?

    /// Asks YouTube now and then until the calling task is cancelled. Another account has
    /// another inbox; the same account's keeps its count.
    func poll(generation: Int, client: any YouTubeClientProtocol) async {
        if self.viewModel == nil || self.generation != generation {
            self.viewModel = YouTubeNotificationsViewModel(client: client)
            self.generation = generation
        }
        await self.viewModel?.poll()
    }
}

// MARK: - IPadNotificationsPolling

private struct IPadNotificationsPolling: ViewModifier {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared

    private struct Key: Equatable {
        let isOn: Bool
        let generation: Int
    }

    func body(content: Content) -> some View {
        let isOn = self.playerBarPlace.hasPlayerBar && !self.settings.showsMusic && self.authService.hasPersonalAccount
        content.task(id: Key(isOn: isOn, generation: self.services.contentGeneration)) {
            guard isOn else { return }
            await IPadNotificationsInbox.shared.poll(
                generation: self.services.contentGeneration,
                client: self.services.youtubeClient
            )
        }
    }
}

// MARK: - IPadNotificationsBell

/// The bell of every page, over the window's one inbox.
private struct IPadNotificationsBell: View {
    @Environment(AppRouter.self) private var router
    @State private var inbox = IPadNotificationsInbox.shared
    @State private var isPresented = false

    var body: some View {
        NotificationsBellButton(unseen: self.inbox.viewModel?.unseenCount ?? 0) {
            self.isPresented = true
        }
        .sheet(isPresented: self.$isPresented) {
            if let viewModel = self.inbox.viewModel {
                NotificationsSheet(viewModel: viewModel) { video in
                    self.isPresented = false
                    self.router.open(video: video)
                }
            }
        }
    }
}

#if DEBUG

    // MARK: - IPadTabTour

    /// `-SpectoTabTour <seconds>`, for checking the window's tabs on an iPad nobody taps
    /// (docs/mobile.md): that long after launch, selects each tab of the tab bar in turn, that long
    /// apart. Then it pushes a page onto the first tab, as a tap on a list does, and goes back.
    /// Last, on the last tab before Search, the window narrows to the iPad's own tabs, as Split
    /// View does, and widens again. Each step logs the tab on screen.
    ///
    /// Shorts is left out: its tab plays a short at once, and a short played signed in goes into
    /// the account's watch history (seen on the iPad, 2026-12-13).
    @MainActor
    enum IPadTabTour {
        static func runIfAsked(router: AppRouter, player: YouTubePlayerService) async {
            let seconds = UserDefaults.standard.double(forKey: "SpectoTabTour")
            guard seconds > 0 else { return }
            let place = PlayerBarPlace.shared
            // Each wait ends the run if the window's task is cancelled.
            do {
                try await Task.sleep(for: .seconds(seconds))
                guard place.hasPlayerBar else {
                    DiagnosticsLogger.ui.info("Test run: no tab tour, the window has no player bar")
                    return
                }
                // The Search button before Search was ever on screen: its page is built now.
                let search: AppTab = SettingsManager.shared.showsMusic ? .musicSearch : .search
                router.toggleSearch(search)
                Self.log("Search button, first time:", router)
                try await Task.sleep(for: .seconds(seconds))
                router.toggleSearch(search)
                Self.log("Search button again:", router)
                try await Task.sleep(for: .seconds(seconds))
                let tabs = router.tabs.filter { $0 != .dock(.shorts) }
                for tab in tabs {
                    router.selectedTab = tab
                    Self.log("tab", router)
                    try await Task.sleep(for: .seconds(seconds))
                }
                guard let first = tabs.first else { return }
                let page: MobileRoute = SettingsManager.shared.showsMusic ? .musicBrowse(.newReleases) : .playlists
                router.selectedTab = first
                router.open(page)
                Self.log("pushed a page on", router)
                try await Task.sleep(for: .seconds(seconds))
                // Another tab and back: the pushed page is still there, as the Mac's tab bar only
                // selects (`IPadMacTabBar`).
                if tabs.count > 1 {
                    router.selectedTab = tabs[1]
                    Self.log("tab", router)
                    try await Task.sleep(for: .seconds(seconds))
                    router.selectedTab = first
                    Self.log("back on the pushed page of", router)
                    try await Task.sleep(for: .seconds(seconds))
                }
                // The Search button over a page opened from Search: Search again, and then the tab
                // Search covered, with its pushed page.
                router.toggleSearch(search)
                router.open(page)
                Self.log("a page over Search:", router)
                try await Task.sleep(for: .seconds(seconds))
                router.toggleSearch(search)
                Self.log("Search button over it:", router)
                try await Task.sleep(for: .seconds(seconds))
                router.toggleSearch(search)
                Self.log("Search button again:", router)
                try await Task.sleep(for: .seconds(seconds))
                router.popToRoot(first)
                guard tabs.count > 1 else { return }
                router.selectedTab = tabs[tabs.count - 2]
                Self.log("tab", router)
                try await Task.sleep(for: .seconds(seconds))
                place.update(hasPlayerBar: false, player: player)
                try await Task.sleep(for: .seconds(0.5))
                Self.log("narrow:", router)
                try await Task.sleep(for: .seconds(seconds))
                place.update(hasPlayerBar: true, player: player)
                try await Task.sleep(for: .seconds(0.5))
                Self.log("wide again:", router)
            } catch {
                return
            }
        }

        private static func log(_ step: String, _ router: AppRouter) {
            let tab = String(describing: router.selectedTab)
            let tabs = router.tabs.map { String(describing: $0) }.joined(separator: " ")
            DiagnosticsLogger.ui.info("Test run: \(step, privacy: .public) \(tab, privacy: .public) of \(tabs, privacy: .public)")
        }
    }
#endif
