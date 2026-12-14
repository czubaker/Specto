import SwiftUI

// MARK: - IPadWindowTabs

/// The Mac's tabs, in a window with the Mac's player bar (`PlayerBarPlace`): the source's tabs in
/// the Mac's order, from the same settings (`TabBarLayout`). They are the tab view's tabs, with
/// the system's tab bar hidden. The Mac's tab bar in the middle of every page's bar picks the ones
/// it shows (`IPadMacTabBar`); the account menu opens the ones it hides, as on the Mac
/// (`IPadAccountMenuButton`); and the Mac's Search button opens Search.
@MainActor
enum IPadWindowTabs {
    /// A tab picked in the Mac's tab bar. Over the video's page, as the Mac's tab bar takes its
    /// video page away: the page goes into the player bar and the tab comes up, at its first page
    /// when it is the tab under the page.
    @MainActor
    static func select(_ tab: AppTab, router: AppRouter) {
        router.minimizeWatchPage()
        router.select(tab)
    }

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

    /// The Mac's tab bar shows the tab, in a window with that bar, and the tab's first page has a
    /// large title: the bar says where the window is, so the page doesn't say it again in large
    /// type, as the Mac's pages don't (`IPadWindowTabScreen`). A tab only the account menu opens
    /// keeps its large title. One under the bar's More menu leaves it too, as on the Mac: UIKit
    /// doesn't draw a large title asked for while the page is on screen, so the rule can't follow
    /// the window's width past the More menu (seen on the iPad, 2026-12-14, turning it).
    static func leavesTitleToBar(_ tab: AppTab) -> Bool {
        guard PlayerBarPlace.shared.hasPlayerBar, !IPadWindowTabScreen.asksForInlineTitle(tab) else { return false }
        let settings = SettingsManager.shared
        if settings.showsMusic {
            return settings.musicTabs.visibleTabs.contains { AppTab(music: $0) == tab }
        }
        return settings.youtubeTabs.visibleTabs.contains { AppTab(youtube: $0) == tab }
    }
}

// MARK: - IPadPushedPageTitle

/// The title of a page pushed onto a tab's stack. A page that doesn't say how to show its title
/// takes the page under it's way, so the first one pushed on a tab whose first page leaves its
/// title to the bar asks for the large title it had over that page before: in a wide iPad window
/// that is a tab the Mac's tab bar shows (`IPadWindowTabs.leavesTitleToBar`), under the bottom tab
/// bar every tab (`TabFirstPageTitle`) but those whose first page was inline already. A page
/// that asks for an inline title keeps it: its own asking wins over this. Every other page asks
/// for `.automatic`, which is what UIKit is told for a pushed page that asks for nothing (seen on
/// the iPad, 2026-12-14). Always a mode and never none, so a tab moved into or out of the bar
/// doesn't make the page anew.
struct IPadPushedPageTitle: ViewModifier {
    let tab: AppTab
    /// The first page pushed onto the tab's stack.
    let isFirst: Bool

    @State private var playerBarPlace = PlayerBarPlace.shared

    func body(content: Content) -> some View {
        content.navigationBarTitleDisplayMode(self.isFirst && self.firstPageLeftItsLargeTitle ? .large : .automatic)
    }

    private var firstPageLeftItsLargeTitle: Bool {
        if self.playerBarPlace.hasPlayerBar {
            return IPadWindowTabs.leavesTitleToBar(self.tab)
        }
        return !IPadWindowTabScreen.asksForInlineTitle(self.tab)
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
        // A tab the bar shows leaves its large title to the bar (`IPadWindowTabs.leavesTitleToBar`).
        // The page keeps its title, which the Back button's menu, VoiceOver and the app switcher
        // read; it is shown inline, where the Mac's tab bar stands in for it (`IPadMacTabBar`).
        // Not `toolbar(removing: .title)`: that takes the tab bar away and leaves the large title
        // (seen on the iPad, 2026-12-14). Otherwise `.large`, which is what UIKit is told for a
        // stack's first page that asks for nothing; a page that asks for inline itself keeps it,
        // as its own asking wins. Always a mode and never none, so a tab moved into or out of the
        // bar doesn't make the page anew.
        self.screen
            .navigationBarTitleDisplayMode(IPadWindowTabs.leavesTitleToBar(self.tab) ? .inline : .large)
    }

    /// The tab's first page asks for an inline title itself, so it has no large title to leave to
    /// the bar, and a page pushed on it takes that way (`IPadPushedPageTitle`). It follows the
    /// screens below: Search, Shorts, a playlist (Watch Later and Liked Videos, signed in; signed
    /// out they push nothing), and YouTube Music's pages but Home and Library.
    static func asksForInlineTitle(_ tab: AppTab) -> Bool {
        switch tab {
        case .search, .musicSearch, .music(.search), .dock(.shorts), .dock(.watchLater), .dock(.likedVideos),
             .music(.explore), .music(.charts), .music(.newReleases), .music(.moodsAndGenres), .music(.likedMusic),
             .music(.history), .music(.podcasts):
            true
        default:
            false
        }
    }

    @ViewBuilder private var screen: some View {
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
    /// (`ModeToolbarItem`, `NotificationsToolbarItem`, `AccountToolbarItem`). `tourTab` names the
    /// tab whose first page this is: the tour points at that bar's controls (`IPadTour`).
    func iPadWindowToolbar(tourTab: AppTab? = nil) -> some View {
        self.modifier(IPadWindowToolbarModifier(tourTab: tourTab))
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

    /// The window's top bar over the video's page, in a wide window (`IPadWatchPageTopBar`).
    func iPadWatchPageTopBar() -> some View {
        self.modifier(IPadWatchPageTopBar())
    }
}

// MARK: - IPadWindowToolbarModifier

private struct IPadWindowToolbarModifier: ViewModifier {
    let tourTab: AppTab?

    @State private var playerBarPlace = PlayerBarPlace.shared

    func body(content: Content) -> some View {
        // An iPhone's pages keep their bars as they are.
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.toolbar {
                if self.playerBarPlace.hasPlayerBar {
                    IPadWindowToolbarItems(tourTab: self.tourTab)
                }
            }
            // The Mac's tab bar takes the system's place (`IPadMacTabBar`).
            .toolbarVisibility(self.playerBarPlace.hasPlayerBar ? .hidden : .automatic, for: .tabBar)
        } else {
            content
        }
    }
}

// MARK: - IPadWatchPageTopBar

/// The window's top bar over the video's page, as the Mac's toolbar stays over its video page.
///
/// The page is a cover over the tabs, whose own bar is underneath it: this is the same bar in the
/// same place, so it stands still while the page comes and goes. On its way into the player bar
/// the page fades, and this bar with it, so the one underneath takes over without a change.
///
/// The stack is there on every iPad, in a narrow window too with its bar hidden: a window that
/// grows or shrinks past the width that brings the bar never rebuilds the page or its video.
private struct IPadWatchPageTopBar: ViewModifier {
    @Environment(WatchPageDrag.self) private var drag
    @State private var playerBarPlace = PlayerBarPlace.shared

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            NavigationStack {
                content
                    .toolbar {
                        if self.playerBarPlace.hasPlayerBar {
                            IPadWindowToolbarItems(pageMorph: MiniPlayerMorph(
                                progress: self.drag.progress,
                                target: MiniPlayerGeometry.shared.pictureFrame
                            ))
                        }
                    }
                    .toolbarVisibility(self.playerBarPlace.hasPlayerBar ? .visible : .hidden, for: .navigationBar)
                    // No title of its own: the middle is the tabs', as on every tab's page.
                    .navigationBarTitleDisplayMode(.inline)
                    // See-through, as the cover is, for the tabs to show while the page goes.
                    .containerBackground(.clear, for: .navigation)
            }
        } else {
            content
        }
    }
}

// MARK: - IPadWindowToolbarItems

/// As the Mac's toolbar has them: its tab bar in the middle, then at the end the bell, which only
/// YouTube has, Search, the other source and the account.
private struct IPadWindowToolbarItems: ToolbarContent {
    /// Over the video's page, the page on its way into the player bar, which the bar fades with.
    var pageMorph: MiniPlayerMorph?
    /// The tab whose first page this bar is on, for the tour (`IPadTour`).
    var tourTab: AppTab?

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            IPadMacTabBar()
                .fadesWithWatchPage(self.pageMorph)
                .iPadTourAnchor(.tabs, onFirstPageOf: self.tourTab)
        }
        // The bar draws the round buttons' glass itself (`toolbarItemBackground`).
        .sharedBackgroundVisibility(.hidden)
        // One item, so the buttons stand as close as the Mac's and apart from the tabs: as items
        // of their own the toolbar set them 20 points apart, as far as from the tabs, and the
        // two ends read as one row (seen on the iPad, 2026-12-14).
        ToolbarItem(placement: .topBarTrailing) {
            IPadWindowTrailingButtons(tourTab: self.tourTab)
                .fadesWithWatchPage(self.pageMorph)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

private extension View {
    @ViewBuilder
    func fadesWithWatchPage(_ morph: MiniPlayerMorph?) -> some View {
        if let morph {
            self.staysBehind(morph)
        } else {
            self
        }
    }
}

// MARK: - IPadWindowTrailingButtons

/// The bell, Search, the other source and the account, each a circle of its own glass, as close
/// together as the Mac's toolbar sets them (`ToolbarSpacer(.fixed)`).
private struct IPadWindowTrailingButtons: View {
    /// The tab whose first page this bar is on, for the tour (`IPadTour`).
    var tourTab: AppTab?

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
                .iPadTourAnchor(.search, onFirstPageOf: self.tourTab)
            IPadSourceSwitch()
                .iPadTourAnchor(.sourceSwitch, onFirstPageOf: self.tourTab)
            IPadAccountMenuButton()
                .iPadTourAnchor(.accountMenu, onFirstPageOf: self.tourTab)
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
                select: { self.select(AppTab(music: $0)) }
            )
        } else {
            let tabs = self.settings.youtubeTabs.visibleTabs
            ToolbarTabBar(
                tabs: tabs,
                selection: tabs.first { AppTab(youtube: $0) == self.router.selectedTab },
                maxWidth: self.maxWidth,
                accessibilityIdentifier: { "tab.\($0.id)" },
                select: { self.select(AppTab(youtube: $0)) }
            )
        }
    }

    private func select(_ tab: AppTab) {
        IPadWindowTabs.select(tab, router: self.router)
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
            // Over the video's page, Search is opened, whatever the tab under the page:
            // `openSearch` puts the page away first, as a tab picked there does.
            if self.router.isWatchPagePresented {
                self.router.openSearch(search)
            } else {
                self.router.toggleSearch(search)
            }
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

/// The Mac's source button: a round button with two arrows, one left and one right, on either
/// side (`AppSource.switchSymbol`). A tap switches to the other source, as the iPad's own switch
/// does (`ModeToolbarItem`).
struct IPadSourceSwitch: View {
    @Environment(AppRouter.self) private var router
    @State private var settings = SettingsManager.shared

    var body: some View {
        let target: AppSource = self.settings.showsMusic ? .video : .music
        let title = Self.title(switchingTo: target)
        Button {
            Self.switchSource(router: self.router)
        } label: {
            Image(systemName: AppSource.switchSymbol)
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
    /// A bell's list is open: the tour waits for it (`IPadTour`).
    var isListOpen = false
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
        .onChange(of: self.isPresented) { _, isOpen in
            self.inbox.isListOpen = isOpen
        }
        // A bell that goes with its list open (the window narrowed, the source switched) takes
        // the list with it, and hears no change of its own to say so.
        .onDisappear {
            if self.isPresented {
                self.inbox.isListOpen = false
            }
        }
    }
}

#if DEBUG

    // MARK: - IPadTabPick

    /// `-SpectoSelectTab <tabs>`, for checking tabs on an iPad nobody taps (docs/mobile.md): six
    /// seconds after launch picks each tab named (`TabBarTab.id`s such as `Shorts` or `Watch
    /// Later`, of the source on screen, comma-separated; `Search` opens Search) in the window's
    /// top bar, as a tap does, seven seconds apart, and then the bar's first tab. Each step logs
    /// the tab on screen.
    ///
    /// Shorts plays a short at once, and a short played signed in goes into the account's watch
    /// history: picking it needs the user's OK, each time.
    @MainActor
    enum IPadTabPick {
        static func runIfAsked(router: AppRouter) async {
            guard let ids = UserDefaults.standard.string(forKey: "SpectoSelectTab") else { return }
            let settings = SettingsManager.shared
            let first: AppTab? = settings.showsMusic
                ? settings.musicTabs.visibleTabs.first.map { AppTab(music: $0) }
                : settings.youtubeTabs.visibleTabs.first.map { AppTab(youtube: $0) }
            let names = ids.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first, !names.isEmpty else { return }
            // Each wait ends the run if the window's task is cancelled.
            do {
                try await Task.sleep(for: .seconds(6))
                guard PlayerBarPlace.shared.hasPlayerBar else {
                    DiagnosticsLogger.ui.info("Test run: no tab pick, the window has no player bar")
                    return
                }
                for name in names {
                    if name == "Search" {
                        router.openSearch(settings.showsMusic ? .musicSearch : .search)
                    } else if let tab = Self.tab(id: name, showsMusic: settings.showsMusic) {
                        IPadWindowTabs.select(tab, router: router)
                    } else {
                        DiagnosticsLogger.ui.info("Test run: no tab \(name, privacy: .public) to pick")
                        continue
                    }
                    DiagnosticsLogger.ui.info("Test run: picked \(String(describing: router.selectedTab), privacy: .public)")
                    try await Task.sleep(for: .seconds(7))
                }
                IPadWindowTabs.select(first, router: router)
                DiagnosticsLogger.ui.info("Test run: back on \(String(describing: router.selectedTab), privacy: .public)")
            } catch {
                return
            }
        }

        private static func tab(id: String, showsMusic: Bool) -> AppTab? {
            showsMusic
                ? NavigationItem.tab(id: id).map { AppTab(music: $0) }
                : YouTubeNavigationItem.tab(id: id).map { AppTab(youtube: $0) }
        }
    }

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
                // Another tab and back: the pushed page is still there. Each of the iPad's tabs
                // keeps its own pages, where the Mac's tab bar drops them (`YouTubeContentView`).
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

    // MARK: - IPadTitleCheck

    /// `-SpectoTitleCheck <seconds>`, for the tabs' titles on an iPad nobody taps (docs/mobile.md):
    /// in a wide window, that long apart, on YouTube Home, Explore pushed over it, Settings (a page
    /// that asks for an inline title) pushed over it and Explore over that, Explore as a tab the
    /// bar hides, Watch Later (a tab whose page asks for an inline title) and Explore over it, and
    /// Home in a window too narrow for the bar and wide again; in YouTube Music,
    /// Home and New Releases, whose page asks for an inline title itself. Each step logs the
    /// titles of the navigation stack on screen, how each asks for its large title, and the one
    /// the Back button's menu offers, which the screenshots can't show.
    @MainActor
    enum IPadTitleCheck {
        static func runIfAsked(router: AppRouter, player: YouTubePlayerService) async {
            let seconds = UserDefaults.standard.double(forKey: "SpectoTitleCheck")
            guard seconds > 0 else { return }
            do {
                try await Task.sleep(for: .seconds(seconds))
                guard PlayerBarPlace.shared.hasPlayerBar else {
                    DiagnosticsLogger.ui.info("Test run: no title check, the window has no player bar")
                    return
                }
                let steps: [(String, () -> Void)] = if SettingsManager.shared.showsMusic {
                    [
                        ("Music Home, a tab in the bar", { router.go(to: .musicHome) }),
                        ("New Releases, a tab the bar hides", { router.go(to: AppTab(music: .newReleases)) }),
                        ("back to Music Home", { router.go(to: .musicHome) }),
                    ]
                } else {
                    [
                        ("Home, a tab in the bar", {
                            router.popToRoot(.home)
                            router.go(to: .home)
                        }),
                        ("Explore pushed over Home", { router.open(.explore) }),
                        ("Settings, which asks for an inline title, pushed over Home", {
                            router.popToRoot(.home)
                            router.open(.settings)
                        }),
                        ("Explore pushed over Settings", { router.open(.explore) }),
                        ("Explore, a tab the bar hides", {
                            router.popToRoot(.home)
                            router.go(to: AppTab(youtube: .explore))
                        }),
                        ("Watch Later, a tab in the bar whose page asks for an inline title", {
                            router.go(to: AppTab(youtube: .watchLater))
                        }),
                        ("Explore pushed over Watch Later", { router.open(.explore) }),
                        ("back to Home", {
                            router.popToRoot(AppTab(youtube: .watchLater))
                            router.go(to: .home)
                        }),
                        ("Home in a narrow window", {
                            PlayerBarPlace.shared.update(hasPlayerBar: false, player: player)
                        }),
                        ("Home wide again", { PlayerBarPlace.shared.update(hasPlayerBar: true, player: player) }),
                    ]
                }
                for (step, action) in steps {
                    action()
                    try await Task.sleep(for: .seconds(seconds))
                    Self.log(step)
                }
                DiagnosticsLogger.ui.info("Test run: title check done")
            } catch {
                return
            }
        }

        private static func log(_ step: String) {
            let navigation = Self.navigationOnScreen()
            let titles: [String] = navigation?.viewControllers.map { controller in
                let item = controller.navigationItem
                return "\(item.title ?? "none") (large title mode \(item.largeTitleDisplayMode.rawValue))"
            } ?? []
            let back = navigation?.navigationBar.backItem?.title ?? "none"
            DiagnosticsLogger.ui.info(
                "Test run: \(step, privacy: .public): titles \(titles.joined(separator: " > "), privacy: .public), Back menu \(back, privacy: .public)"
            )
        }

        /// The navigation controller of the tab on screen: the one whose view is in a window.
        private static func navigationOnScreen() -> UINavigationController? {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            func search(_ controller: UIViewController) -> UINavigationController? {
                if let navigation = controller as? UINavigationController, navigation.viewIfLoaded?.window != nil {
                    return navigation
                }
                for child in controller.children {
                    if let found = search(child) {
                        return found
                    }
                }
                return nil
            }
            return windows.lazy.compactMap(\.rootViewController).compactMap(search).first
        }
    }

#endif
