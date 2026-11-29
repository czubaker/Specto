# ADR-0052: Tabs in the toolbar instead of a sidebar

## Status

Accepted. Supersedes the toolbar customization of
[ADR-0050](0050-toolbar-and-player-bar-customization.md) (the player bar's
customization stays), the YouTube sidebar order and playlist rows of
[ADR-0044](0044-youtube-navigation-customization.md), and pinning playlists
and albums to the music sidebar.

## Context

The main window was a `NavigationSplitView`: a sidebar per source (sections,
the source toggle, the profile and account switcher, pinned or listed
playlists) beside the page, and a toolbar the user arranged together with the
player bar. Pages show their own large header, so a page's name also showed
in the toolbar as the window title. The redesign follows current macOS and
YouTube clients: the page fills the window, and navigation lives in a fixed
toolbar. Nothing the sidebar or toolbar did may be lost, except toolbar
customization and pinning playlists to the sidebar, which the user gave up.

## Decision

- **No sidebar.** `MainWindow` shows the selected section's navigation stack
  across the whole window (`YouTubeContentView` on the YouTube side) and puts
  `MainWindowToolbar` on it, outside the stacks, so pushed pages keep the
  toolbar. A page's own toolbar items would land after the account menu, so
  pages add none: Music History's refresh sits in its header, and the watch
  page's Ask is drawn by the window's toolbar (below). The Settings window
  has the same tab capsule instead of its sidebar (ADR-0051), and the
  player bar moved out of the pages into the window (ADR-0054).
- **The toolbar is fixed.** Leading: Back (`ToolbarBackButton`, as before,
  dimmed on a section's first page), then, when the app mode shows both
  experiences, the source switcher (♪ / ▶). On macOS 26 AppKit puts both in
  one glass capsule — it ignores a fixed space at the leading end, and a clear
  item to split them is at least 44pt wide — so the switcher starts with a
  thin divider, like a back/forward pair. Middle: the section tabs
  (`ToolbarTabBar`) as text in one glass capsule, the selected tab on a soft
  grey pill, thin separators between the others; picking the selected tab
  again pops its stack, as reselecting a sidebar row did. Trailing: the
  watch page's Ask Gemini while a watch page is on top (each watch page
  registers its conversation with `YouTubeViewModelStore`, and the toolbar
  takes the one for the route on top of the path, since a covered page gets
  no `onDisappear`), Search (⌘F), YouTube's notifications with a personal
  account, and the account avatar. No window title (`.toolbar(removing: .title)`); pages keep
  `navigationTitle` for the Window menu.
- **Glass.** The tab capsule and the switcher use the toolbar's own Liquid
  Glass item background on macOS 26, as its buttons do, and draw a
  `compatGlass` capsule only before it (`toolbarItemBackground()`). A
  control's own `glassEffect` inside a toolbar item adapted its text to the
  wrong appearance in renders, and two layers would stack. The avatar photo
  hides the shared background; the person symbol (signed out, guest, loading)
  sits on it like the other buttons.
- **Tabs that don't fit go into More ›**, last first. The toolbar centers the
  tab capsule in the window, so `ToolbarTabBarLayout` gives it the window's
  width less twice the wider end (window buttons, Back, the switcher; Search,
  notifications, the avatar, and room for one page button), measured on
  macOS 26, and fits as many tabs as that allows beside More. The standard
  tabs fit the narrowest window (980pt) in English.
- **Tabs per source.** `TabBarLayout<Tab>` stores every tab's order and which
  are hidden, with the tabs the saving version knew (`knownTabs`), so a tab a
  later version adds starts as it does by default. One tab always stays;
  Podcasts also hides where the account has none. YouTube: Home,
  Subscriptions, Watch Later, History, Playlists, Shorts; Explore and Liked
  Videos are available but off. YouTube Music: Home, Explore, Charts, Liked
  Music, Library, History; Moods & Genres, New Releases, and Podcasts are
  available but off. Search is not a tab. Personal tabs show while signed out
  or in guest mode and lead to the existing sign-in page, so the bar doesn't
  change with the account. A saved YouTube sidebar order that the user
  changed becomes the tab order (sections in turn, the new defaults'
  visibility); the old key stays as it was.
- **Customizing tabs.** The account menu's Tabs in Bar › turns tabs on and
  off; the customization sheet's Sidebar page became a Tabs page, for both
  sources, which orders them (and turns them on and off) with a preview of the
  capsule. View → Customize Tabs…, and Customize Tabs… beside Customize
  Player Bar… in the Music and YouTube settings panes, open it. A tab that's
  off stays one click away: the account menu lists the switched-off tabs
  right under the account, checked while their page is on screen.
- **The account menu** (`AccountMenuButton`; its contents are data,
  `AccountMenuContent`, so each state is testable) holds what the sidebar's
  footer and the toolbar held: the account (a header with its name), Switch
  Account › (every account checked as in the popover, then Guest Mode), Sign
  Out through `AccountSwitcherSignOutFlow` with its Sign Out Incomplete alert,
  or Sign In when signed out, and Retry when the accounts failed to load; then
  Settings…, Tabs in Bar ›, Switch to YouTube / YouTube Music (mode both),
  Appearance ›; then YouTube's Refresh, Zoom In, and Zoom Out, or YouTube
  Music's Command Bar (Apple Intelligence) and New Playlist… (the sidebar's
  Playlists header had it); then Customize Player Bar… and Customize Watch
  Page… (YouTube). Each of these stays in the menu bar's menus where it was.
  The avatar is the current account's photo (its initial while it loads).
- **The player bar layout has no toolbar area** (`PlayerBarArea.toolbar` and
  the toolbar-only items — Back, Refresh, Notifications, Zoom, Command Bar,
  the Customize buttons, Separator — are gone). A layout saved with player
  controls in the toolbar gets them back on the bar when it loads: each where
  it stands in the standard layout, after the standard items before it, or at
  the end of the side that suits it; the layout is then saved without the
  toolbar. The watch page's Hide What the Toolbar Shows had nothing left to
  hide and is gone; its saved key is ignored.
- **Pinning is gone.** `SidebarPinnedItem`, `SidebarPinnedItemsManager`, Add
  to Sidebar on playlist pages, and the pin bookkeeping in playlist deletion
  are removed, as are the YouTube sidebar's playlist rows and its
  `.playlist(id:)` section. Library (Music) and Playlists (YouTube) are where
  playlists live. What a user had pinned isn't lost: the pins were one list
  shared by every account, so each signed-in account's Favorites take them
  once, when that account's favorites are on screen
  (`FavoritesManager.migrateSidebarPins()`), in their order. The file
  (`sidebar-pins.json`) stays; `sidebar-pins.migrated-scopes.json` beside it
  lists the accounts that have taken them.
- **Accessibility identifiers move with their controls**: the sidebars' row
  identifiers are on the tabs (`sidebar.home`, `youtubeSidebar.Home`, …) and on
  Search, the profile identifiers on the avatar, the source toggle's on the
  switcher, and the account switcher's on the menu items.
- **Shortcuts are unchanged.** ⌘1/⌘2/⌘3 still open Home, Explore, and Library
  (Playlists on YouTube), whether or not they are tabs; ⌘F, ⇧⌘R, ⇧⌘Y, ⌘K,
  and the zoom shortcuts work as before.

## Consequences

- A new section is a `NavigationItem` or `YouTubeNavigationItem` case added
  to its `standardOrder` (and to `standardHidden` to start off).
- The toolbar's look and order are fixed in code; a new toolbar control goes
  into `MainWindowToolbar`, or into the account menu, with its width counted
  in `ToolbarTabBarLayout`.
- A button a page adds to the toolbar sits after the avatar.
- UI tests that opened the account popover from the sidebar's profile button
  need updating for the menu.
