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
- **The toolbar is fixed.** Leading: Back and Forward
  (`ToolbarBackButton`, `ToolbarForwardButton`), which AppKit puts in one
  glass capsule, as in Safari, and which show only when they can be used:
  no Back on a section's first page, no Forward until Back has closed
  something (below), and no capsule when neither applies. Middle: the section tabs
  (`ToolbarTabBar`) as text in one glass capsule, the selected tab on a soft
  grey pill, thin separators between the others; picking the selected tab
  again pops its stack, as reselecting a sidebar row did. Trailing: the
  watch page's Ask Gemini while a watch page is on top (each watch page
  registers its conversation with `YouTubeViewModelStore`, and the toolbar
  takes the one for the route on top of the path, since a covered page gets
  no `onDisappear`), YouTube's notifications with a personal account,
  Search, then, when the app mode shows both experiences, the button to the
  other source (`ToolbarSourceButton`: YouTube's ▶ on the YouTube Music
  side, ♪ on the YouTube side, "Switch to YouTube" or "Switch to YouTube
  Music"), and the account avatar, each in a circle of its own. Search and
  the source button keep their places on both sides; the bell, which only
  YouTube has, comes before them. The source
  button replaced a ♪ / ▶ switcher beside Back, which looked glued to it: at
  the leading end AppKit puts every item in Back's capsule — it ignores a
  fixed space there, and a clear item to split them is at least 44pt wide —
  so it sits after Search, right before the avatar. No window title (`.toolbar(removing: .title)`); pages keep
  `navigationTitle` for the Window menu.
- **Back and Forward** (`NavigationHistory`). Back goes back from the pushed
  page on top, found by an anchor view each pushed page carries (SwiftUI
  detaches a covered page's views from the window). Forward opens again what
  Back closed: Back keeps a step for each page it pops — or, for All Episodes,
  which a flag pushes, for the page it closes — and Forward replays them,
  newest first. The toolbar's buttons, View → Back and Forward (⌘[ and ⌘]),
  and the trackpad's page swipe (right to go back, left to go forward, which
  the main window's content tracks, with its chevron at the trailing edge)
  all go through it. Any other navigation clears Forward, as in a browser:
  each stack reports its path changes (`navigationSwipeBack(path:)`), and a
  step whose path no longer matches is stale; a step for a stack that went
  away is stale too; and the main window clears Forward when the section or
  the source changes, since the music stacks start over then.
- **Search toggles.** The Search button opens Search and puts the cursor in
  its field; on Search, a second click leaves it the way it came: back to the
  tab Search covered and the page that was on it. The button is accented only
  while the Search page itself is on screen; over a page opened from its
  results (a channel, say) it isn't, and a click shows the results again. Each section's stack notes
  its path as it changes (the main window names the stack with
  `navigationStackKey`), Search notes the section it covers however it opens
  (the button, ⌘F, the command bar), and leaving puts the path back: a music
  section's new stack takes it when it appears, YouTube's shared path when
  `YouTubeContentView` changes section, which would otherwise empty it. With
  nothing noted (Search on screen from launch) it goes to the first tab. ⌘F
  only opens Search, or on Search goes back to its first page.
- **Refresh is a command, not a gesture.** View → Refresh, the account menu's
  Refresh (both sources), ⌘R in YouTube, and ⇧⌘R refresh the page on screen.
  Pull to refresh is gone, with its spinner at the top of Home; the YouTube
  Music pages that had it, or `.refreshable`, offer their refresh with
  `musicPageRefreshable(_:)` instead (`MusicPageRefresh`): the pushed page on
  top, or the section's page when nothing is pushed, and Refresh dims on a
  page without one. YouTube's pages already refreshed through
  `YouTubePageRefresh`.
- **Glass.** The tab capsule uses the toolbar's own Liquid Glass item
  background on macOS 26, as its buttons do, and draws a `compatGlass`
  capsule only before it (`toolbarItemBackground()`). A
  control's own `glassEffect` inside a toolbar item adapted its text to the
  wrong appearance in renders, and two layers would stack. The avatar photo
  hides the shared background; the person symbol (signed out, guest, loading)
  sits on it like the other buttons.
- **Tabs that don't fit go into More ›**, last first. The toolbar centers the
  tab capsule in the window, so `ToolbarTabBarLayout` gives it the window's
  width less twice the wider end (window buttons, Back and Forward; the
  source button, Search, notifications, the avatar, and room for one page
  button), measured on macOS 26, and fits as many tabs as that allows beside
  More. The standard tabs fit a 980pt window in English; narrower windows
  (down to 640pt, ADR-0068) keep at least the first tab beside More.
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
  Appearance ›; then Refresh, and YouTube's Zoom In and Zoom Out, or YouTube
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
  Search, the profile identifiers on the avatar, the source toggle's segment
  identifier for the source the source button opens on that button
  (`sidebar.sourceToggle.video` on the YouTube Music side), and the account
  switcher's on the menu items. Back and Forward are `mainWindow.back` and
  `mainWindow.forward`.
- **Shortcuts.** ⌘1/⌘2/⌘3 still open Home, Explore, and Library (Playlists on
  YouTube), whether or not they are tabs; ⌘F, ⇧⌘R, ⇧⌘Y, ⌘K, and the zoom
  shortcuts work as before. ⌘[ and ⌘] are Back and Forward. In YouTube, ⌘R
  refreshes the page, as a browser reloads, and Repeat (still ⌘R in YouTube
  Music) gives it up there; ⇧⌘R refreshes in both.

## Consequences

- A new section is a `NavigationItem` or `YouTubeNavigationItem` case added
  to its `standardOrder` (and to `standardHidden` to start off).
- The toolbar's look and order are fixed in code; a new toolbar control goes
  into `MainWindowToolbar`, or into the account menu, with its width counted
  in `ToolbarTabBarLayout`.
- A button a page adds to the toolbar sits after the avatar.
- A new navigation stack applies `navigationSwipeBack(path:)` for Back,
  Forward, and Search's way back, and a new page with a refresh applies
  `musicPageRefreshable(_:)` (YouTube Music) or `youtubePageRefreshable(_:)`
  (YouTube) rather than `.refreshable`, which View → Refresh can't reach.
- UI tests that opened the account popover from the sidebar's profile button
  need updating for the menu.
