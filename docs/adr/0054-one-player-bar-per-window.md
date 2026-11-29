# ADR-0054: One Player Bar per Window, Shown Only When Needed

## Status

Accepted. Amends [ADR-0052](0052-tabs-instead-of-a-sidebar.md); replaces
the "PlayerBar on every navigable view" rule in `docs/architecture.md`.

## Context

Every music page added the player bar itself, with
`.safeAreaInset(edge: .bottom) { PlayerBar() }`: inside the old
`NavigationSplitView` detail column, an inset around a section's navigation
stack didn't reach the pages pushed onto it, so each pushed page brought its
own. Without the sidebar (ADR-0052), the inset around the stack does reach
them, and a pushed page's bar sat on top of the section's: two bars, one
above the other, as soon as anything was opened from a section (Liked Music,
an album, an artist).

The bar also showed with nothing loaded, as an empty "not playing" capsule,
and the main window kept its bar while a pop-out window that carries its own
controls played the same source.

## Decision

- **Music: one bar, owned by the window.** `MainWindow` puts the bar
  (`musicPlayerBarInset()`) around the section on screen, outside its
  navigation stack, so every page pushed onto it shares the bar, and
  switching tabs or pushing a page keeps the same bar instead of building a
  new one. Pages add none.
- **The page on screen still shapes the bar.** Its links push onto the
  section's stack, and a link to the album or artist page already on screen
  stays inert. That used to reach the bar through the environment of the
  page that hosted it; now it comes up from the pages as a preference
  (`PlayerBarPageContextKey`) and the window's bar sets the same environment
  values the bar always read:
  - each section's stack applies `playerBarMusicNavigation(path:)` to the
    `NavigationStack`, which stamps its push action on the preference. The
    action's equality is a per-stack ID, so the bar hears of a new action
    only when another section is on screen, not on every render;
  - each page pushed onto a music stack declares itself with
    `playerBarPage(albumIDs:artistID:)` (an album page its IDs, an artist
    page its ID, any other page nothing). A stack reports every page on it,
    covered ones included, from the root up, so the last page that declares
    itself is the one on top; a page that declares nothing would leave a
    covered album's IDs in force, which is why every pushed page declares
    itself.
- **YouTube keeps a bar per page**, inside the stack, as before: an inset on
  a stack's root page doesn't reach the pages pushed over it, so there is
  exactly one bar on screen, and the pages decide it (the watch page hands
  the controls to its video with Show Controls on Video, feeds drop the bar
  then, Shorts keeps it). The shared `youtubePlayerBarInset(isHidden:)`
  applies the visibility rules below.
- **A bar shows only when it has something to control**
  (`PlayerBarVisibility`): a track or video, or a queue, on that source. A
  placeholder track stands in from the moment playback is asked for, so the
  bar appears at once. It slides in and out with the content's inset (a
  fade with Reduce Motion) and gives its space back when it goes.
- **No main-window bar while a pop-out carries one.** YouTube Music's mini
  player and YouTube's pop-out window have their own controls, so the main
  window hides that source's bar while they are on screen, and shows it
  again when they close, dock back, or go to the Dock (the pop-out's
  `isFloatingWindowMiniaturized`, as the mini player already reported). The
  music video window has no controls of its own, so the bar stays while it
  is open.
- Pages no longer drop the bar while they show a load error: it belongs to
  the window and keeps controlling what plays.
- The macOS 15 fallback (`SimplePlaylistDetailView`) declares its page like
  `PlaylistDetailView`.

## Consequences

- A new music page pushed onto a stack applies `.playerBarPage()` (with its
  album or artist), never a bar; a new music section's stack applies
  `playerBarMusicNavigation(path:)` to its `NavigationStack`.
- A new YouTube page applies `youtubePagePlayerBarInset()` as before.
- A link the bar is still resolving (an artist found by name) opens on the
  stack on screen when it resolves, even if the user moved on meanwhile; a
  page's own bar used to go, and cancel the lookup, when the user left the
  page.
- The queue and lyrics panels still leave room for the bar at the bottom,
  also while it is hidden.
