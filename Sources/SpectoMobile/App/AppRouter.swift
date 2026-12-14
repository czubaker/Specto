import Observation
import SwiftUI

// MARK: - MobileRoute

/// A page the app can push onto a tab's navigation stack. A video's page is not one of them:
/// it lies over the tabs (`AppRouter.watchedVideo`).
enum MobileRoute: Hashable {
    case channel(id: String, name: String?)
    case playlist(id: String, title: String?)
    case history
    case playlists
    case explore
    case shorts
    case settings
    /// The settings of the app's YouTube part, and of its YouTube Music part.
    case youtubeSettings
    case musicSettings
    /// What Home is made of, and in which order.
    case homeLayout
    /// You: the account and its library. A tab of its own only when the tab bar is set up so.
    case you
    case musicPlaylist(id: String, title: String?)
    case musicArtist(id: String, name: String?)
    /// All of an artist's songs, and all of one of the artist's shelves: albums, episodes.
    case musicArtistSongs(TopSongsDestination)
    case musicArtistSeeAll(ArtistSeeAllDestination)
    case musicLikedSongs
    /// What the account has listened to on YouTube Music.
    case musicHistory
    /// One of YouTube Music's own pages of shelves: Explore, Charts and the like.
    case musicBrowse(MusicBrowsePage)
    /// A mood or genre: its playlists.
    case musicMood(browseId: String, params: String?, title: String)
    /// YouTube Music's podcasts, and one show with its episodes.
    case podcasts
    case podcastShow(PodcastShow)
}

// MARK: - AppTab

/// The app's tabs.
enum AppTab: Hashable {
    case home
    /// One of the two places between Home and Search that Settings fills (`DockItem`). In a
    /// window with the Mac's player bar, one of the Mac's YouTube tabs (`IPadWindowTabs`).
    case dock(DockItem)
    case search
    // YouTube Music's own tabs, shown in place of the ones above while the app shows music.
    case musicHome
    case musicLibrary
    case musicSearch
    /// One of the Mac's other YouTube Music tabs, in a window with the Mac's player bar.
    case music(NavigationItem)
}

// MARK: - DockItem

/// What can stand in one of the tab bar's two free places. Home and Search are always there.
enum DockItem: String, CaseIterable, Identifiable {
    case subscriptions
    case watchLater
    case likedVideos
    case playlists
    case history
    case explore
    case shorts
    case you

    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .subscriptions: String(localized: "Subscriptions")
        case .watchLater: String(localized: "Watch Later")
        case .likedVideos: String(localized: "Liked Videos")
        case .playlists: String(localized: "Playlists")
        case .history: String(localized: "History")
        case .explore: String(localized: "Explore")
        case .shorts: String(localized: "Shorts")
        case .you: String(localized: "You")
        }
    }

    var systemImage: String {
        switch self {
        case .subscriptions: "play.square.stack"
        case .watchLater: "clock"
        case .likedVideos: "hand.thumbsup"
        case .playlists: "list.and.film"
        case .history: "clock.arrow.circlepath"
        case .explore: "globe"
        case .shorts: "rectangle.portrait.on.rectangle.portrait.angled"
        case .you: "person.crop.circle"
        }
    }
}

extension SettingsManager {
    /// The tab bar's two places between Home and Search.
    var dockItems: [DockItem] {
        get {
            let items = self.dockItemNames.compactMap(DockItem.init(rawValue:))
            return items.count == 2 && items[0] != items[1]
                ? items
                : Self.defaultDockItemNames.compactMap(DockItem.init(rawValue:))
        }
        set {
            self.dockItemNames = newValue.map(\.rawValue)
        }
    }
}

// MARK: - AppRouter

/// Where the app is: the selected tab, each tab's navigation stack, and the video page that
/// lies over all of them.
@MainActor
@Observable
final class AppRouter {
    /// Starts on the home of whichever of YouTube and YouTube Music the app was left showing.
    var selectedTab: AppTab = SettingsManager.shared.showsMusic ? .musicHome : .home {
        didSet {
            if self.selectedTab != .search, self.selectedTab != .musicSearch {
                self.tabBeforeSearch = self.selectedTab
            }
        }
    }

    private var paths: [AppTab: [MobileRoute]] = [:]

    /// The tabs the tab bar shows now, in order (`RootView`).
    private(set) var tabs: [AppTab] = []

    /// The last tab on screen other than Search, however Search was reached, from the tab the app
    /// starts on: where the Mac's Search button goes back to (`toggleSearch`).
    @ObservationIgnored private var tabBeforeSearch: AppTab? = SettingsManager.shared.showsMusic ? .musicHome : .home

    /// The video whose page is open, or was until it was minimized.
    ///
    /// The page covers the tabs rather than being pushed onto one: it comes up from the mini
    /// player and is put away into it again, by its Minimize button or by dragging it down,
    /// whatever state the video is in. Another video opened from the page takes its place, so
    /// leaving the page always leads back to where the user was before watching.
    private(set) var watchedVideo: YouTubeVideo?

    /// Whether that page is up. Putting it away keeps the video, which plays on in the mini player.
    var isWatchPagePresented = false

    /// Counts the requests to put the page away. The page answers one by shrinking its video
    /// into the mini player and then leaving (`WatchPage`).
    private(set) var minimizeRequests = 0

    /// The page that is up was opened from the mini player: it was there at once, and its video
    /// grew out of the mini player's picture, where a page opened from a list slides up.
    private(set) var pageGrowsFromMiniPlayer = false

    /// Counts the taps on Search while Search is already the tab on screen. Its screen answers
    /// one by taking the keyboard to its field, so two taps on Search are enough to start typing.
    private(set) var searchFocusRequests = 0

    @ObservationIgnored private var openings = 0

    func path(for tab: AppTab) -> Binding<[MobileRoute]> {
        Binding(
            get: { self.paths[tab, default: []] },
            set: { self.paths[tab] = $0 }
        )
    }

    /// A tap on the tab bar. A tap on the tab that is already on screen is a request of its
    /// own: for the tab's first page, as everywhere on the iPhone, and on Search for the
    /// keyboard as well.
    func select(_ tab: AppTab) {
        guard tab == self.selectedTab else {
            self.selectedTab = tab
            return
        }
        if !self.paths[tab, default: []].isEmpty {
            self.paths[tab] = []
        }
        if tab == .search || tab == .musicSearch {
            self.searchFocusRequests += 1
        }
    }

    /// The Mac's Search button, in a window with the Mac's tab bar, as the Mac's does
    /// (`MainWindow.toggleSearch`): opens Search and takes the keyboard to its field, as ⌘F does
    /// on the Mac; over a page opened from Search, shows Search again; on Search, goes back to the
    /// tab Search covered.
    func toggleSearch(_ search: AppTab) {
        guard self.selectedTab == search else {
            // Search itself, as ⌘F opens it on the Mac, and not a page left open over it.
            self.paths[search] = []
            self.selectedTab = search
            self.requestSearchFocus(on: search)
            return
        }
        guard self.paths[search, default: []].isEmpty else {
            self.paths[search] = []
            self.requestSearchFocus(on: search)
            return
        }
        let back = self.tabBeforeSearch.flatMap { self.tabs.contains($0) ? $0 : nil } ?? self.tabs.first
        if let back {
            self.selectedTab = back
        }
    }

    /// Whether Search itself is on screen, and not a page opened from it: the Mac's Search
    /// button is tinted then.
    func isShowingSearch(_ search: AppTab) -> Bool {
        self.selectedTab == search && self.paths[search, default: []].isEmpty
    }

    /// Takes the keyboard to Search's field once its screen is up. A screen that is only now
    /// coming up hears a change after it appears, not with it, so the request waits a moment,
    /// as the Mac's does (`MainWindow.openSearch`).
    private func requestSearchFocus(on search: AppTab) {
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            // Not into a field a page now covers.
            guard self.isShowingSearch(search) else { return }
            self.searchFocusRequests += 1
        }
    }

    /// Pushes a page onto the selected tab. From a video's page (its channel, a commenter)
    /// the video is put away first, as the page would otherwise open underneath it.
    func open(_ route: MobileRoute) {
        self.minimizeWatchPage()
        self.paths[self.selectedTab, default: []].append(route)
    }

    /// Opens a video's page, in place of the one that is open.
    ///
    /// `fromMiniPlayer`: the video is the one in the mini player, and the page grows out of it.
    /// `followsPlayer`: the player went on to this video by itself, so the page stays the kind
    /// it is (`PlayerPageChoice`). Anything the viewer picks starts on the page of the part of
    /// the app they picked it in: the music player's in YouTube Music, the video's in YouTube.
    func open(video: YouTubeVideo, fromMiniPlayer: Bool = false, followsPlayer: Bool = false) {
        if !fromMiniPlayer, !followsPlayer {
            let choice = PlayerPageChoice.shared
            if self.isWatchPagePresented, let shown = self.watchedVideo {
                // Picked on the page of another video (its Up Next): the page stays the kind
                // the viewer is looking at.
                choice.start(on: choice.page(for: shown.videoId))
            } else {
                choice.start(on: SettingsManager.shared.showsMusic ? .music : .video)
            }
        }
        self.watchedVideo = video
        self.openings += 1
        guard !self.isWatchPagePresented else { return }
        self.pageGrowsFromMiniPlayer = fromMiniPlayer && MiniPlayerGeometry.shared.pictureFrame.width > 1
        guard self.pageGrowsFromMiniPlayer else {
            self.isWatchPagePresented = true
            return
        }
        // Up at once, without the slide from below: the move is the page's own.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            self.isWatchPagePresented = true
        }
    }

    /// Puts the video's page away; the video goes on in the mini player.
    func minimizeWatchPage() {
        guard self.isWatchPagePresented else { return }
        self.minimizeRequests += 1
        // Should the page not answer (it is only just coming up), it still goes, unless it
        // was opened again meanwhile.
        let opening = self.openings
        Task {
            try? await Task.sleep(for: .seconds(1))
            if self.isWatchPagePresented, self.openings == opening {
                self.isWatchPagePresented = false
            }
        }
    }

    /// Whether this video's page is on screen.
    func isShowing(videoId: String) -> Bool {
        self.isWatchPagePresented && self.watchedVideo?.videoId == videoId
    }

    func popToRoot(_ tab: AppTab) {
        self.paths[tab] = []
    }

    /// The tab bar shows these tabs now. A selected tab that is gone (taken out in Settings, or
    /// the window narrowed or widened to another set) gives way to the first one, so the window
    /// never shows a blank tab.
    func show(tabs: [AppTab]) {
        self.tabs = tabs
        if let first = tabs.first, !tabs.contains(self.selectedTab) {
            self.selectedTab = first
        }
    }

    /// You, from the account button: its tab when the tab bar has one, a page otherwise.
    func openYou() {
        if !SettingsManager.shared.showsMusic, self.tabs.contains(.dock(.you)) {
            self.minimizeWatchPage()
            self.selectedTab = .dock(.you)
        } else if self.paths[self.selectedTab, default: []].last != .you {
            self.open(.you)
        }
    }

    /// Switches the app to YouTube Music, for a link to one of its pages.
    private func showMusic() {
        guard !SettingsManager.shared.showsMusic else { return }
        SettingsManager.shared.showsMusic = true
        self.selectedTab = .musicHome
    }

    /// A `specto://` or YouTube link from outside the app.
    func open(url: URL) {
        guard let content = URLHandler.parse(url) else { return }
        switch content {
        case let .youtubeVideo(videoId, _), let .song(videoId):
            // The link's own title, until the page has loaded the real one (ADR-0059).
            self.open(video: YouTubeVideo(videoId: videoId, title: YouTubePlayerService.linkPlaceholderTitle))
        case let .youtubeChannel(channelId):
            self.open(.channel(id: channelId, name: nil))
        case let .youtubePlaylist(playlistId):
            self.open(.playlist(id: playlistId, title: nil))
        case let .playlist(id), let .album(id):
            self.showMusic()
            self.open(.musicPlaylist(id: id, title: nil))
        case let .artist(id):
            self.showMusic()
            self.open(.musicArtist(id: id, name: nil))
        }
    }
}
