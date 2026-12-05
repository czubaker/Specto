import SwiftUI

// MARK: - MainWindowToolbar

/// The main window's toolbar, which holds its navigation now that there is no
/// sidebar (ADR-0052): Back and Forward at the leading end; the section tabs
/// in the middle; the button to the other source when the app shows both
/// experiences, Search, YouTube's notifications, and the account menu at the
/// trailing end. It's fixed, not customizable, and shows no window title:
/// each page has its own header.
///
/// It sits outside the sections' navigation stacks, so a pushed page keeps
/// it, and adds its own buttons after it.
struct MainWindowToolbar: ToolbarContent {
    let source: AppSource
    let showsSourceButton: Bool
    /// Whether Back and Forward can do anything: as in Safari, they show
    /// only then.
    var canGoBack = false
    var canGoForward = false
    let musicTabs: [NavigationItem]
    let musicSelection: NavigationItem?
    let youtubeTabs: [YouTubeNavigationItem]
    let youtubeSelection: YouTubeNavigationItem?
    let state: MainWindowToolbarState
    let selectMusicTab: (NavigationItem) -> Void
    let selectYouTubeTab: (YouTubeNavigationItem) -> Void
    let search: () -> Void
    /// The Ask Gemini conversation of the YouTube watch page on screen.
    let watchPageAsk: YouTubeAskViewModel?
    /// YouTube's notifications inbox, for a personal account, or the Guest's
    /// inbox of new uploads from its channels (ADR-0071).
    let notifications: YouTubeNotificationsViewModel?
    /// Whether the inbox is the Guest's, which has a tour step of its own.
    let isGuestInbox: Bool
    let openNotification: (YouTubeVideo) -> Void
    /// Whether the account menu shows the account's photo, which sits off
    /// the toolbar's glass.
    let showsAccountPhoto: Bool
    /// Built while the account menu draws, so what it reads (the accounts,
    /// the page on screen) redraws the menu, not the window.
    let accountMenu: @MainActor () -> AccountMenuState
    let performAccountMenuAction: (AccountMenuAction) -> Void

    var body: some ToolbarContent {
        self.backAndForward

        // The toolbar's own glass capsule holds the tabs, as it does its
        // buttons.
        ToolbarItem(placement: .principal) {
            MainWindowTabBar(
                source: self.source,
                musicTabs: self.musicTabs,
                musicSelection: self.musicSelection,
                youtubeTabs: self.youtubeTabs,
                youtubeSelection: self.youtubeSelection,
                showsSourceButton: self.showsSourceButton,
                showsNotifications: self.notifications != nil,
                state: self.state,
                selectMusicTab: self.selectMusicTab,
                selectYouTubeTab: self.selectYouTubeTab
            )
            .tourAnchor(.tabs)
        }

        // A page's own items would land after the account menu, so the
        // watch page's Ask button is drawn here, first in the trailing group
        // (the tab bar leaves room for it).
        if let ask = self.watchPageAsk, ask.isAvailable {
            ToolbarItem(placement: .automatic) {
                YouTubeAskToolbarButton(viewModel: ask)
            }
            self.gap
        }

        // YouTube's notifications, then Search, then the other source: Search
        // and the source button keep their places on both sides, and the
        // bell, which only YouTube has, comes before them.
        if let notifications = self.notifications {
            ToolbarItem(placement: .automatic) {
                YouTubeNotificationsButton(viewModel: notifications, onOpen: self.openNotification)
                    .tourAnchor(.guestNotifications, isEnabled: self.isGuestInbox)
            }
            self.gap
        }

        // Not .primaryAction: on macOS that can land at the leading end.
        ToolbarItem(placement: .automatic) {
            self.searchButton
        }

        // In a circle of its own beside Search, like the other trailing
        // buttons. At the leading end AppKit would put it in the Back and
        // Forward capsule: it ignores a fixed space there, and a clear item
        // to split them is at least 44pt wide.
        if self.showsSourceButton {
            self.gap
            ToolbarItem(placement: .automatic) {
                ToolbarSourceButton()
            }
        }
        if self.showsAccountPhoto {
            // The photo is round on its own, not on the toolbar's glass. The
            // trailing padding puts it as far from the window's right edge as
            // from its top.
            self.ownBackground(placement: .automatic) {
                self.accountMenuButton
                    .padding(.leading, 3)
                    .padding(.trailing, 3)
            }
        } else {
            // A person symbol, on glass like the other buttons.
            self.gap
            ToolbarItem(placement: .automatic) {
                self.accountMenuButton
            }
        }
    }

    private var accountMenuButton: some View {
        AccountMenuToolbarButton(makeState: self.accountMenu, perform: self.performAccountMenuAction)
            .tourAnchor(.accountMenu)
    }

    /// Whether the Search page itself is on screen: a page opened from its
    /// results (Back can return to them) covers it.
    private var isSearchSelected: Bool {
        let onSearchTab = switch self.source {
        case .music: self.musicSelection == .search
        case .video: self.youtubeSelection == .search
        }
        return onSearchTab && !self.canGoBack
    }

    /// Opens Search and puts the cursor in its field, as ⌘F does; on Search,
    /// goes back to the page Search covered.
    private var searchButton: some View {
        Button(action: self.search) {
            Label(String(localized: "Search"), systemImage: "magnifyingglass")
                .foregroundStyle(self.isSearchSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        }
        .help(String(localized: "Search"))
        .tourAnchor(.search)
        .accessibilityAddTraits(self.isSearchSelected ? .isSelected : [])
        .accessibilityIdentifier(
            self.source == .music
                ? AccessibilityID.Sidebar.searchItem
                : AccessibilityID.YouTubeSidebar.item(for: .search)
        )
    }

    /// Keeps the buttons on either side in glass circles of their own. Before
    /// Liquid Glass, buttons share nothing, so there's nothing to split.
    @ToolbarContentBuilder
    private var gap: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .automatic)
        }
    }

    /// One capsule with a thin divider, as in Safari (two items would share
    /// a capsule without it), holding only what can be used: there are no
    /// dimmed Back or Forward buttons. Each combination is an item of its
    /// own: an item that drops a button keeps its old width, which left Back
    /// centered where Back and Forward had been. A property of its own, so
    /// `body` stays small enough for the compiler to type-check in time.
    /// The branches share one concrete type, which keeps the getter quick to
    /// type-check: generic items in each branch took CI's compiler too long.
    @ToolbarContentBuilder
    private var backAndForward: some ToolbarContent {
        if let buttons = self.backForwardButtons {
            switch buttons {
            case .both:
                BackForwardItem(buttons: .both)
            case .back:
                BackForwardItem(buttons: .back)
            case .forward:
                BackForwardItem(buttons: .forward)
            }
        }
    }

    private var backForwardButtons: BackForwardItem.Buttons? {
        switch (self.canGoBack, self.canGoForward) {
        case (true, true): .both
        case (true, false): .back
        case (false, true): .forward
        case (false, false): nil
        }
    }

    /// An item that draws its own glass rather than the toolbar's.
    @ToolbarContentBuilder
    private func ownBackground(placement: ToolbarItemPlacement, @ViewBuilder content: () -> some View) -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: placement) {
                content()
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) {
                content()
            }
        }
    }
}

// MARK: - BackForwardItem

/// Back and Forward's capsule at the toolbar's leading end.
private struct BackForwardItem: ToolbarContent {
    enum Buttons {
        case both
        case back
        case forward
    }

    let buttons: Buttons

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            ControlGroup {
                if self.buttons != .forward {
                    ToolbarBackButton()
                }
                if self.buttons != .back {
                    ToolbarForwardButton()
                }
            }
            .controlGroupStyle(.navigation)
        }
    }
}

// MARK: - MainWindowToolbarState

/// What the toolbar's controls read that changes often: the window's width,
/// which decides how many tabs fit, and the account menu's work in progress.
/// Its own object so a live resize redraws the tab bar alone, not the whole
/// window.
@MainActor
@Observable
final class MainWindowToolbarState {
    var windowWidth: CGFloat = MainWindowLayout.defaultWidth
    var isSigningOut = false
    var isCreatingPlaylist = false
}

// MARK: - AccountMenuToolbarButton

private struct AccountMenuToolbarButton: View {
    let makeState: @MainActor () -> AccountMenuState
    let perform: (AccountMenuAction) -> Void

    var body: some View {
        let button = AccountMenuButton(state: self.makeState(), perform: self.perform)
        // A menu in the toolbar keeps the accessibility label and tooltip it
        // was created with, so a switched account would keep the old name in
        // VoiceOver. A new identity for each label rebuilds it.
        button.id(button.labelIdentity)
    }
}

// MARK: - MainWindowTabBar

/// The active source's tabs, as many as the window has room for.
private struct MainWindowTabBar: View {
    let source: AppSource
    let musicTabs: [NavigationItem]
    let musicSelection: NavigationItem?
    let youtubeTabs: [YouTubeNavigationItem]
    let youtubeSelection: YouTubeNavigationItem?
    let showsSourceButton: Bool
    let showsNotifications: Bool
    let state: MainWindowToolbarState
    let selectMusicTab: (NavigationItem) -> Void
    let selectYouTubeTab: (YouTubeNavigationItem) -> Void

    var body: some View {
        let maxWidth = ToolbarTabBarLayout.maxWidth(
            windowWidth: self.state.windowWidth,
            leadingExtent: ToolbarTabBarLayout.leadingExtent,
            trailingExtent: ToolbarTabBarLayout.trailingExtent(
                showsSourceButton: self.showsSourceButton,
                showsNotifications: self.showsNotifications
            )
        )
        switch self.source {
        case .music:
            ToolbarTabBar(
                tabs: self.musicTabs,
                selection: self.musicSelection,
                maxWidth: maxWidth,
                accessibilityIdentifier: AccessibilityID.Sidebar.item(for:),
                select: self.selectMusicTab
            )
            .accessibilityIdentifier(AccessibilityID.Sidebar.container)
        case .video:
            ToolbarTabBar(
                tabs: self.youtubeTabs,
                selection: self.youtubeSelection,
                maxWidth: maxWidth,
                accessibilityIdentifier: AccessibilityID.YouTubeSidebar.item(for:),
                select: self.selectYouTubeTab
            )
            .accessibilityIdentifier(AccessibilityID.YouTubeSidebar.container)
        }
    }
}

// MARK: - AccessibilityID.YouTubeSidebar

/// The YouTube sidebar's identifiers, now on its tabs, so UI tests and
/// automation still find them.
extension AccessibilityID {
    enum YouTubeSidebar {
        static let container = "youtubeSidebar"

        static func item(for item: YouTubeNavigationItem) -> String {
            "youtubeSidebar.\(item.id)"
        }
    }
}

extension AccessibilityID.Sidebar {
    /// The music sidebar's identifier for `item`, now on its tab.
    static func item(for item: NavigationItem) -> String {
        switch item {
        case .home: self.homeItem
        case .explore: self.exploreItem
        case .search: self.searchItem
        case .charts: self.chartsItem
        case .moodsAndGenres: self.moodsAndGenresItem
        case .newReleases: self.newReleasesItem
        case .podcasts: self.podcastsItem
        case .likedMusic: self.likedMusicItem
        case .library: self.libraryItem
        case .history: self.historyItem
        }
    }
}

// MARK: - FullScreenPlayerToolbarSpacer

/// The toolbar's only item under the full screen player: invisible, and there
/// so the toolbar keeps its height and the traffic lights stay where they are
/// on every other page. An empty toolbar shrinks and lifts them.
struct FullScreenPlayerToolbarSpacer: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.item
                .sharedBackgroundVisibility(.hidden)
        } else {
            self.item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
    }
}
