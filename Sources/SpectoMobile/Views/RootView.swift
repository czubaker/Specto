import SwiftUI

// MARK: - RootView

/// The app's window: the tabs, the mini player over the tab bar (on an iPad wide enough, the
/// Mac's player bar at the foot of the window instead), and the sheets above them.
struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// What sets the Search tab apart from the row of the others, as a circle of its own.
    /// `.prominent` is new in the iOS 27 SDK (Xcode 27); CI's Xcode 26 builds the iOS 26 one.
    private static var searchTabRole: TabRole {
        #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                return .prominent
            }
        #endif
        return .search
    }

    @State private var showLoginSheet = false
    @State private var adBlockingOffer = AdBlockingOffer.shared
    @State private var fullScreen = YouTubeVideoWindowController.shared
    @State private var videoActions = YouTubeVideoActions.shared
    @State private var settings = SettingsManager.shared
    @State private var playerBarPlace = PlayerBarPlace.shared
    /// `showsMiniPlayer`, a step behind: set inside an animation, so the mini player comes and
    /// goes, and the tab bar makes room for it, in a move and not in a jump.
    @State private var miniPlayerIsUp = false

    var body: some View {
        @Bindable var router = self.router

        // Set by hand, so a tap on the tab already on screen is heard too (`AppRouter.select`).
        TabView(selection: Binding(get: { self.router.selectedTab }, set: { self.router.select($0) })) {
            if self.playerBarPlace.hasPlayerBar {
                // The Mac's tabs, picked with the Mac's tab bar, and Search, opened with its Search
                // button (`IPadWindowTabs`).
                ForEach(IPadWindowTabs.items(showsMusic: self.settings.showsMusic)) { item in
                    Tab(item.title, systemImage: item.systemImage, value: item.tab) {
                        TabStack(tab: item.tab) { IPadWindowTabScreen(tab: item.tab) }
                    }
                }
                // No search role: the system's tab bar is hidden here, and a search tab's bar drops
                // the page's middle, the Mac's tab bar with it (seen on the iPad, 2026-12-14).
                Tab(String(localized: "Search"), systemImage: "magnifyingglass", value: self.searchTab) {
                    TabStack(tab: self.searchTab) { IPadWindowTabScreen(tab: self.searchTab) }
                }
            } else if self.settings.showsMusic {
                Tab(String(localized: "Home"), systemImage: "music.note.house", value: AppTab.musicHome) {
                    TabStack(tab: .musicHome) { MusicHomeScreen() }
                }
                Tab(String(localized: "Library"), systemImage: "square.stack", value: AppTab.musicLibrary) {
                    TabStack(tab: .musicLibrary) { MusicLibraryScreen() }
                }
                Tab(String(localized: "Search"), systemImage: "magnifyingglass", value: AppTab.musicSearch, role: Self.searchTabRole) {
                    TabStack(tab: .musicSearch) { MusicSearchScreen() }
                }
            } else {
                Tab(String(localized: "Home"), systemImage: "house", value: AppTab.home) {
                    TabStack(tab: .home) { HomeScreen() }
                }
                // The two places Settings fills. You is reached by the account button at the
                // top of every tab, so it only stands here if asked to.
                ForEach(self.settings.dockItems) { item in
                    Tab(item.title, systemImage: item.systemImage, value: AppTab.dock(item)) {
                        TabStack(tab: .dock(item)) { DockItemScreen(item: item) }
                    }
                }
                // The search role only sets the tab apart, as a circle of its own beside the
                // others. The field is `SearchScreen`'s own: the system's, which turns the tab
                // bar into the field, showed no field at all on iOS 27.2.
                Tab(String(localized: "Search"), systemImage: "magnifyingglass", value: AppTab.search, role: Self.searchTabRole) {
                    TabStack(tab: .search) { SearchScreen() }
                }
            }
        }
        .modifier(AdaptiveTabStyle())
        .background {
            if UIDevice.current.userInterfaceIdiom == .pad {
                TabSlideFromOutside(selection: self.router.selectedTab)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: self.miniPlayerIsUp) {
            MiniPlayerView()
        }
        .iPadPlayerBar(isShown: self.playerBarPlace.hasPlayerBar)
        .modifier(NotificationsPolling())
        .modifier(SponsorBlockSkipping())
        .modifier(SidewaysFullScreen())
        .onChange(of: self.hasPlayerBar, initial: true) { _, hasPlayerBar in
            self.playerBarPlace.update(hasPlayerBar: hasPlayerBar, player: self.player)
        }
        .onChange(of: self.showsMiniPlayer, initial: true) { _, shows in
            TabBarMotion.settle {
                withAnimation(.smooth(duration: 0.4)) {
                    self.miniPlayerIsUp = shows
                }
            }
        }
        // The video's page lies over the tabs, see-through where it isn't, so it can be
        // dragged down onto them (`WatchPage`).
        .fullScreenCover(isPresented: $router.isWatchPagePresented) {
            WatchPage(growsFromMiniPlayer: self.router.pageGrowsFromMiniPlayer)
        }
        .fullScreenCover(isPresented: self.fullScreenBinding) {
            FullScreenVideoView()
        }
        .sheet(isPresented: self.$showLoginSheet) {
            LoginSheet()
        }
        // Over the video's page the page itself presents the offer (`WatchPage`).
        .sheet(isPresented: Binding(
            get: { self.adBlockingOffer.isPresented && !self.router.isWatchPagePresented },
            set: { self.adBlockingOffer.isPresented = $0 }
        )) {
            AdBlockingOfferSheet()
        }
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            self.adBlockingOffer.presentOnFirstLaunch()
        }
        .overlay(alignment: .top) {
            if let toast = self.videoActions.toast {
                ToastBanner(toast: toast)
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(3))
                        self.videoActions.clearToast(id: toast.id)
                    }
            }
        }
        .animation(.snappy, value: self.videoActions.toast)
        .task(id: self.authService.startupState) {
            await self.runStartup()
        }
        .onChange(of: self.authService.state) { oldState, newState in
            self.handleAuthStateChange(from: oldState, to: newState)
        }
        // Once it is known whose videos will play: the web player's store depends on it.
        .task(id: self.webPlayerWarmUpID) {
            guard self.authService.state != .initializing else { return }
            MobilePlaybackController.shared.warmUpWebPlayer(
                webKitManager: self.services.webKit,
                playerService: self.player,
                usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore
            )
            // The downloads load their pages in the same store.
            VideoDownloads.shared.start(webKit: self.services.webKit, auth: self.authService)
        }
        .onChange(of: self.authService.needsReauth) { _, needsReauth in
            if needsReauth {
                self.showLoginSheet = true
            }
        }
        // The tab the user is on may just have left the tab bar: taken out in Settings, or the
        // window narrowed or widened to another set of tabs.
        .onChange(of: self.shownTabs, initial: true) { _, tabs in
            self.router.show(tabs: tabs)
        }
        .iPadNotificationsPolling()
        .iPadWindowWidthTracking()
        // The Specto tour, in a wide window (`IPadTour`).
        .iPadTour(isSheetUp: self.showLoginSheet || self.adBlockingOffer.isPresented)
        .appAppearance()
        .iPadSignOutFailureAlert()
        .iPadYouTubeRefreshShortcut()
        // ⌘= zooms in too, as on the Mac.
        .youtubeGridZoomEqualsShortcut(isEnabled: IPadGridZoom.shared.canZoomIn(router: self.router))
        #if DEBUG
            .task {
                await IPadTabTour.runIfAsked(router: self.router, player: self.player)
            }
            .task {
                await IPadRefreshCheck.runIfAsked(router: self.router)
            }
            .task {
                await IPadCommandCheck.runIfAsked(router: self.router)
            }
            .task {
                await IPadTitleCheck.runIfAsked(router: self.router, player: self.player)
            }
            .task {
                await IPadTabPick.runIfAsked(router: self.router)
            }
            .task {
                await IPadGridZoomCheck.runIfAsked(router: self.router)
            }
            .task {
                await SearchOnceCheck.openSearchIfAsked(router: self.router)
            }
        #endif
            .onChange(of: self.router.isWatchPagePresented, initial: true) { _, isUp in
                // A short on a video's page is a video like any other (`ShortsFeedPlayback`).
                ShortsFeedPlayback.shared.isCovered = isUp
            }
            .onChange(of: self.player.popInRequest) { _, video in
                guard let video else { return }
                // The page comes up without the system's slide, which holds only if nothing else
                // changes after it in this step: so the request is cleared first.
                self.player.consumePopInRequest()
                self.router.open(video: video, fromMiniPlayer: true)
            }
            .onChange(of: self.player.skipNavigationRequest) { _, video in
                // Next or Previous while the watch page is up: the page follows the player. From
                // short to short in the Shorts feed it is the feed that follows, where it stands.
                guard let video else { return }
                let staysInFeed = !self.router.isWatchPagePresented
                    && ShortsFeedPlayback.shared.plays(video.videoId, in: self.player)
                if self.player.surfaceLocation == .inline, !staysInFeed {
                    self.router.open(video: video, followsPlayer: true)
                }
                self.player.consumeSkipNavigationRequest()
            }
            .onChange(of: self.scenePhase, initial: true) { _, phase in
                self.services.playbackSession.scenePhaseChanged(to: phase)
                // An iPhone app can live for days without a launch, so every return to it is a
                // chance to ask for a new release of the ad blocker; the asking itself is daily.
                if phase == .active {
                    AddonInstaller.checkForUpdatesInBackground()
                }
            }
            .onChange(of: self.player.currentVideo?.videoId, initial: true) { _, videoId in
                SponsorBlockController.shared.videoChanged(to: videoId)
                // The player was closed: what plays next starts with the page of its own kind.
                if videoId == nil {
                    PlayerPageChoice.shared.forget()
                }
            }
            // Signed out in Europe, YouTube's web player holds a video until its cookie question
            // is answered. Watched from here and not from the video's page, so a video that was
            // put away into the mini player while it loaded is watched too.
            .task(id: "\(self.player.currentVideo?.videoId ?? "") \(self.authService.hasPersonalAccount)") {
                guard !self.authService.hasPersonalAccount, let videoId = self.player.currentVideo?.videoId else { return }
                await CookieChoice.shared.watch(videoId: videoId, player: self.player)
            }
    }

    private var webPlayerWarmUpID: String {
        "\(self.authService.state == .initializing) \(self.authService.shouldUseCookieFreePlaybackDataStore)"
    }

    /// The mini player shows while a video plays away from its page. It is also there under
    /// the page itself, so it is already in its place when the page is dragged down. A window
    /// with the player bar has the bar for that instead.
    private var showsMiniPlayer: Bool {
        self.player.currentVideo != nil
            && !self.playerBarPlace.hasPlayerBar
            && (self.player.surfaceLocation == .floating || self.router.isWatchPagePresented)
    }

    private var searchTab: AppTab {
        self.settings.showsMusic ? .musicSearch : .search
    }

    /// The tabs the tab bar shows, in its order.
    private var shownTabs: [AppTab] {
        if self.playerBarPlace.hasPlayerBar {
            return IPadWindowTabs.items(showsMusic: self.settings.showsMusic).map(\.tab) + [self.searchTab]
        }
        if self.settings.showsMusic {
            return [.musicHome, .musicLibrary, .musicSearch]
        }
        return [.home] + self.settings.dockItems.map { .dock($0) } + [.search]
    }

    /// The window is an iPad's, wide enough for the Mac's player bar (`PlayerBarPlace`).
    private var hasPlayerBar: Bool {
        PlayerBarPlace.hasPlayerBar(idiom: UIDevice.current.userInterfaceIdiom, horizontalSizeClass: self.horizontalSizeClass)
    }

    /// Full screen from anywhere but the video's page, which presents its own (`WatchPage`):
    /// one view can't cover the window while another already does.
    private var fullScreenBinding: Binding<Bool> {
        Binding(
            get: { self.fullScreen.isFullScreen && !self.router.isWatchPagePresented },
            set: { self.fullScreen.setFullScreen($0, for: self.player) }
        )
    }

    /// Finds out whether a saved session is still good, then loads its accounts. Runs again
    /// whenever the auth service's startup state settles, as the Mac app's root task does.
    private func runStartup() async {
        guard let startupState = self.authService.startupState else { return }
        let signOutSequence = self.authService.signOutSequence
        guard await self.authService.checkLoginStatusForStartup(expectedState: startupState),
              !Task.isCancelled,
              self.authService.startupState == startupState,
              self.authService.signOutSequence == signOutSequence
        else { return }
        self.accountService.authenticationIdentityDidChange()
        await self.accountService.fetchAccounts()
    }

    private func handleAuthStateChange(from oldState: AuthService.State, to newState: AuthService.State) {
        switch newState {
        case .initializing:
            break
        case .loggingIn:
            self.showLoginSheet = true
        case .loggedOut:
            self.showLoginSheet = false
            if oldState.isLoggedIn {
                self.player.stop()
                self.accountService.clearAccounts()
                self.services.resetForAccountChange()
                ShortsFeedPlayback.shared.playsSignedOut = false
            }
        case .loggedIn:
            self.showLoginSheet = false
            if oldState == .loggingIn || oldState == .loggedOut {
                self.services.resetForAccountChange()
                // What YouTube did with the last account's shorts says nothing about this one's.
                ShortsFeedPlayback.shared.playsSignedOut = false
                self.player.reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: false)
            }
        }
    }
}

// MARK: - SponsorBlockSkipping

/// SponsorBlock: jumps over a marked part the moment the video enters it; never in an ad or a
/// live stream, which SponsorBlock doesn't mark, as on the Mac (`YouTubeSponsorBlockSkipper`).
///
/// Apart from `RootView` because it reads the player's position: read there, every playback tick
/// would build the whole window again.
private struct SponsorBlockSkipping: ViewModifier {
    @Environment(YouTubePlayerService.self) private var player

    func body(content: Content) -> some View {
        content.onChange(of: self.player.progress) { _, progress in
            self.skipMarkedPart(at: progress)
        }
    }

    private func skipMarkedPart(at progress: Double) {
        guard !self.player.isShowingAd,
              self.player.currentVideo?.isLive != true, !self.player.currentMediaIsLive,
              let target = SponsorBlockController.shared.skipTarget(
                  videoId: self.player.currentVideo?.videoId,
                  progress: progress,
                  duration: self.player.duration
              )
        else { return }
        self.player.seek(to: target)
    }
}

// MARK: - DockItemScreen

/// The first screen of one of the tab bar's two chosen places.
struct DockItemScreen: View {
    @Environment(AuthService.self) private var authService

    let item: DockItem

    var body: some View {
        switch self.item {
        case .subscriptions:
            SubscriptionsScreen()
        case .you:
            LibraryScreen(isTab: true)
        case .explore:
            ExploreScreen(isTab: true)
        case .shorts:
            ShortsScreen(isTab: true)
        case .watchLater, .likedVideos, .playlists, .history:
            Group {
                if self.authService.hasPersonalAccount {
                    self.accountScreen
                } else {
                    SignInPrompt(message: String(localized: "Sign in for your library"))
                        .navigationTitle(self.item.title)
                }
            }
            .toolbar {
                ModeToolbarItem()
                NotificationsToolbarItem()
                AccountToolbarItem()
            }
        }
    }

    @ViewBuilder
    private var accountScreen: some View {
        switch self.item {
        case .watchLater:
            PlaylistScreen(playlistId: "WL", title: self.item.title)
        case .likedVideos:
            PlaylistScreen(playlistId: "LL", title: self.item.title)
        case .playlists:
            PlaylistsScreen()
        case .history:
            HistoryScreen()
        case .subscriptions, .explore, .shorts, .you:
            EmptyView()
        }
    }
}

// MARK: - AdaptiveTabStyle

/// A tab bar on an iPhone, tabs that can become a sidebar on an iPad. The iPhone gets the plain
/// tab bar by name: under the sidebar style its Search tab stays in the row with the others
/// instead of standing apart.
private struct AdaptiveTabStyle: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.tabViewStyle(.sidebarAdaptable)
        } else {
            content.tabViewStyle(.tabBarOnly)
        }
    }
}

// MARK: - TabStack

/// A tab's navigation stack, with the pages every tab can push.
struct TabStack<Root: View>: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppServices.self) private var services

    let tab: AppTab
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: self.router.path(for: self.tab)) {
            self.root()
                // A tab's first screen is the account's own (feed, subscriptions, library), so
                // it starts over when the signed-in identity changes. Pushed pages stay.
                .id(self.services.contentGeneration)
                .iPadWindowToolbar(tourTab: self.tab)
                .modifier(TabFirstPageTitle())
                .navigationDestination(for: MobileRoute.self) { route in
                    self.page(for: route)
                        .iPadWindowToolbar()
                        .modifier(IPadPushedPageTitle(
                            tab: self.tab,
                            isFirst: self.router.path(for: self.tab).wrappedValue.first == route
                        ))
                }
        }
        // An iPhone's tabs slide past each other. An iPad's fade one into the other, and are
        // told to from beside the tabs (`TabSlideFromOutside`).
        .background {
            if UIDevice.current.userInterfaceIdiom == .phone {
                TabSlide()
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }

    /// A page pushed onto the stack.
    @ViewBuilder
    private func page(for route: MobileRoute) -> some View { // swiftlint:disable:this cyclomatic_complexity
        switch route {
        case let .channel(id, name):
            ChannelScreen(channelId: id, name: name)
        case let .playlist(id, title):
            PlaylistScreen(playlistId: id, title: title)
        case .history:
            HistoryScreen()
        case .playlists:
            PlaylistsScreen()
        case .explore:
            ExploreScreen()
        case .shorts:
            ShortsScreen()
        case .downloads:
            DownloadsScreen()
        case .settings:
            SettingsScreen()
        case .youtubeSettings:
            YouTubeSettingsScreen()
        case .musicSettings:
            MusicSettingsScreen()
        case .homeLayout:
            HomeLayoutScreen()
        case .you:
            LibraryScreen(isTab: false)
        case let .musicPlaylist(id, title):
            MusicPlaylistScreen(playlistId: id, title: title)
        case let .musicArtist(id, name):
            MusicArtistScreen(artistId: id, name: name)
        case let .musicArtistSongs(destination):
            MusicArtistSongsScreen(destination: destination)
        case let .musicArtistSeeAll(destination):
            MusicArtistSeeAllScreen(destination: destination)
        case .musicLikedSongs:
            MusicLikedSongsScreen()
        case .musicHistory:
            MusicHistoryScreen()
        case let .musicBrowse(page):
            MusicSectionsScreen(page: page)
        case let .musicMood(browseId, params, title):
            MusicSectionsScreen(mood: MoodCategory(browseId: browseId, params: params, title: title))
        case .podcasts:
            PodcastsScreen()
        case let .podcastShow(show):
            PodcastShowScreen(show: show)
        }
    }
}

// MARK: - TabFirstPageTitle

/// A tab's first page under the bottom tab bar (the iPhone, a narrow iPad window) draws no title:
/// the tab bar already names the page, as the Mac's tab bar does for its tabs' pages
/// (`YouTubeTabPageTitle`) and a wide iPad window's (`IPadWindowTabs.leavesTitleToBar`). The page
/// keeps its title, which the Back button of a page pushed on it and VoiceOver read; it is asked
/// for inline, so no large title's band is left, and taken off the bar. A page pushed on the tab
/// keeps its own (`IPadPushedPageTitle`). In a window with the Mac's player bar this asks for
/// nothing: the page's own asking stands (`IPadWindowTabScreen`).
private struct TabFirstPageTitle: ViewModifier {
    @State private var playerBarPlace = PlayerBarPlace.shared

    func body(content: Content) -> some View {
        let leavesTitleToTabBar = !self.playerBarPlace.hasPlayerBar
        content
            .navigationBarTitleDisplayMode(leavesTitleToTabBar ? .inline : .automatic)
            .toolbar(removing: leavesTitleToTabBar ? .title : nil)
            .environment(\.leavesTitleToTabBar, leavesTitleToTabBar)
    }
}

extension EnvironmentValues {
    /// The page is a tab's first under the bottom tab bar, which names it (`TabFirstPageTitle`).
    /// For a page that says itself whether its title is drawn, whose saying wins.
    @Entry var leavesTitleToTabBar = false
}

// MARK: - ToastBanner

struct ToastBanner: View {
    let toast: YouTubeVideoActions.Toast

    var body: some View {
        Label(self.toast.message, systemImage: self.toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityAddTraits(.isStaticText)
    }
}
