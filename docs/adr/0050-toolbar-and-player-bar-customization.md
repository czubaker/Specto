# ADR-0050: One customization sheet for the toolbar and the player bar

## Status

Accepted. Supersedes the toolbar part of
[ADR-0044](0044-youtube-navigation-customization.md). The toolbar part is
superseded by [ADR-0052](0052-tabs-instead-of-a-sidebar.md): the toolbar is
fixed, and the sheet edits the player bar.

## Context

The window toolbar used AppKit's own customization (`toolbar(id:)`, View →
Customize Toolbar…), and the player bars used Kaset's sheet (ADR-0042). Users
wanted to move player controls (play/pause, skips, captions, the sleep timer,
…) up into the toolbar as well, and to arrange both in one place rather than
two unrelated sheets. AppKit's palette can only offer items declared in code
and can't share a layout with the bars.

## Decision

- The toolbar is one more area of each source's `PlayerBarConfiguration`
  (`PlayerBarArea.toolbar`). An item still appears at most once (spaces
  repeat), so moving a button up takes it off the bar.
- Items say where they may go. Buttons that read well as toolbar buttons may
  go in the toolbar or on the bar, and most of them in YouTube's video
  settings (gear) menu too, where they become menu items (AirPlay…, Share…,
  Like and Watch Later as checkmarks, Save to Playlist and Sleep Timer as
  submenus); volume, Subscribe, and spaces stay out of the menu. Media details
  blocks (artwork, title, thumbnail, avatar, details, the Subscribe button) go
  on the bar's sides or in the toolbar, where they sit without a glass
  background. There the details block is as wide as its lines need, so a
  title shows whole, and narrows (its title scrolling) only when the
  toolbar runs out of room: AppKit overflows an item it can't fit rather
  than narrowing it unless the item has a minimum and maximum size, so
  `ToolbarItemFlexibleWidth` sets those (deprecated, but still what AppKit
  goes by), starting the block at its narrowest so it's never in the
  overflow menu, where its content isn't drawn. Mix tracks and Float on Top
  (detached window only) stay on the bar. The toolbar's own buttons are
  items too, allowed only there: Back, Command Bar, and Customize for YouTube
  Music; Back, Refresh, Notifications, Zoom, Customize Watch Page, and
  Customize for YouTube; Separator for both.
- `PlayerBarItemKind.standardToolbar` is the toolbar as it was (Back, a
  Flexible Space, then Command Bar; or Refresh and Notifications). A layout saved before this change decodes with
  it, so nothing moves until the user customizes; an emptied toolbar stays
  empty.
- The window draws `WindowToolbar`, the toolbar area's items in order, each a
  plain `ToolbarItem`. As in Finder, Flexible Space takes the room left over:
  the items before the first one go to the leading end (`.navigation`), items
  between two go to the middle (`.principal`), and the rest to the trailing
  end (`.automatic`), where everything sits when there is none. Space is a
  clear 18pt item without a glass background, so it shows as a gap and splits
  Liquid Glass groups. AppKit leaves 16pt between the sidebar's section and
  the first button but only 4pt between a button and an item without a
  background (thumbnail, avatar, details), and none between two of those, so
  those items take the difference as padding (`ToolbarSpacing`): 16pt beside
  a button, 10pt between two, as on the player bar. Separator keeps the
  buttons on either side from sharing one glass capsule: between two buttons
  it's a `ToolbarSpacer(.fixed)` (8pt each); beside an item without a
  background it adds 8pt of padding to it, so separators work as small,
  stackable spaces. At the leading end AppKit ignores the fixed space, so a
  separator between two buttons there is a clear item, about as wide as
  Space (AppKit doesn't make toolbar items narrower than 44pt). All of this
  is measured on macOS 26; earlier toolbars keep AppKit's own spacing, and
  separators draw nothing there. Items that draw nothing right now
  (rating when signed out, captions without tracks, Command Bar without Apple
  Intelligence) are left out, as on the bars.
- Bar buttons render through `PlayerBarIconButton`/`PlayerBarIconMenu`, which
  read `\.playerBarItemStyle`: on the bar they keep their capsule look; in the
  toolbar they become ordinary toolbar buttons and menus, so the toolbar's
  hover, grouping, and Icon and Text labels apply. Controls that were private
  to the bars have small toolbar versions (`MusicToolbarItem`,
  `YouTubeToolbarItem`); volume becomes a slider in a popover.
- The sheet (View → Customize Toolbar and Player Bar…, the bar's context menu,
  the YouTube gear menu, and the Customize toolbar item) shows the toolbar as
  a strip above the bar preview, laid out as in the window (Flexible Space
  stretches; without one, the items sit at the trailing end), and one palette
  for both, grouped by what items do (Now Playing,
  Playback, Video Settings, Library and Sharing, Panels and Windows, Toolbar
  Buttons, Spacing). For YouTube it has a Sidebar tab too, which reorders each
  sidebar section (View → Customize Sidebar…, or right-click the sidebar);
  ⌘-dragging in the sidebar still works.
- The toolbar's Zoom is two plain buttons: as a `ControlGroup` it became an
  AppKit item group whose buttons AppKit validated and kept disabled.
- The watch page's "Hide What the Player Bar Shows" looks only at the bar's
  areas; a separate "Hide What the Toolbar Shows" does the same for the
  toolbar, so either can be on alone.
- Back is a toolbar item like the others. Pushed pages hide the navigation
  stack's own back button (`navigationBarBackButtonHidden`), which macOS put
  after any leading items. Each pushed page carries an anchor view that tells
  `ToolbarBackNavigation` when it's in the window (a covered page's views are
  detached), so Back dims on a section's root page. The standard toolbars,
  and any layout saved before Back existed, start with Back and a Flexible
  Space, so the other items stay at the trailing end. The layout records
  every item its version knew (`knownItems`), so removing Back sticks.
- The toolbar is applied to the detail column and to each pushed page (whose
  toolbar replaces the column's), from a `WindowToolbar` the split view puts
  in the environment, not to the split view: a toolbar on the split view
  places every `ToolbarSpacer` at the toolbar's start, before the sidebar
  toggle, so Separator split nothing.
- AppKit's toolbar customization is gone, and its saved configuration no
  longer applies. A right-click (or Control-click) anywhere in the title bar
  offers Customize Toolbar…, which opens this sheet. Keyboard shortcuts that
  toolbar buttons carried live in the menus (⇧⌘R Refresh, ⌘K Command Bar).

## Consequences

- A new toolbar-capable control is an item whose `allowedAreas` include
  `.toolbar`, with a case in the source's toolbar item view.
- Toolbar items can't be reordered by dragging in the window itself; the
  sheet is the one place to arrange them.
