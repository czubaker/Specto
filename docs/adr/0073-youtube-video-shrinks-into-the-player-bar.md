# ADR-0073: A YouTube video you leave shrinks into the player bar

## Status

Accepted.

## Context

Leaving the watch page of a playing YouTube video (Home, Back, a channel link) popped the video
out into the floating window. A toggle in Settings (**Pop Out Video When Navigating Away**, on by
default) could only swap that for stopping the video. The maintainer wanted the video to stay in
the main window instead, the way a phone app shrinks a video into a mini player when you swipe it
down, with the player bar holding it.

## Decision

- **A choice instead of a toggle.** Settings → YouTube → **When You Leave a Playing Video** offers
  **Shrink into Player Bar**, **Pop Out to a Window**, and **Stop**
  (`SettingsManager.youtubeLeaveVideoBehavior`, key `settings.youtube.leaveVideoBehavior`).
  - Never set, it's **Shrink into Player Bar**.
  - The old toggle carries over: a stored on becomes Pop Out, a stored off becomes Stop. The old
    key is only read, never written, so going back to an older build keeps its own value.
  - A **paused** video still stops when you leave it, whatever the choice, as before. The setting
    is about a playing video, and a paused one left behind in the bar (or a window) is clutter the
    user didn't ask for.
- **A fourth surface location.** `YouTubePlayerService.SurfaceLocation.playerBar` joins `.inline`,
  `.floating` and `.none`. The same singleton watch web view moves into the bar with the same
  `NSView` reparenting the floating window uses (`ensureInHierarchy`), so playback carries on with
  no reload and the extension host's active tab stays that web view.
- **A fixed slot at the bar's leading end** (`YouTubePlayerBarSurfaceSlot`).
  - 71 × 40 points, 16:9, inset 6 points from the capsule's top, bottom and end, with leading
    corners concentric with the capsule's end (radius 20) and 8-point trailing corners.
  - It isn't one of the bar's customizable items. It shows in the main window's bar while a video
    is current and either the video is in the bar or Shrink is chosen. With Pop Out or Stop chosen
    the bar stays as it was. The pop-out window's bar never shows it.
  - With the video elsewhere it shows the current video's thumbnail, and the Thumbnail item steps
    aside so the bar doesn't show the same picture twice.
  - A click takes the video back to its watch page; the watch view adopts the surface as it does
    from the floating window. That's all the slot does: nothing shows over the video on hover.
    VoiceOver offers **Pop Out to a Window** and **Close Video** as actions on it. (1.7.0 showed
    those as buttons on hover, over a dimmed video; the maintainer found them redundant with the
    bar's own buttons, and the dimming poked out past the slot's rounded corners. See the update
    below.)
  - The video crossfades in over the thumbnail. A real shrink from the watch page into the bar
    would need a snapshot animated across two view hierarchies; it isn't worth the risk of a
    stutter at the moment the page changes.
  - Moving between the slot and a page, WebKit keeps showing its last frame at the old size, in
    the top-left corner, until the page draws at the new one. The container covers the video in
    black until the page has drawn two animation frames since the move (about a quarter of a
    second), or for 500 ms at most when it doesn't say so. Moves that change the size less than
    twofold, such as one watch page handing the video to the next, aren't covered.
- **One bar holds the video at a time.** Every YouTube page carries its own bar (ADR-0054), and
  during a push or pop two pages' bars are in the window together. `YouTubePlayerBarSurfaceSlots`
  keeps the slots that are in a window in the order they arrived: only the newest claims the web
  view, and when it leaves, the newest one left takes over. Without it, whichever bar SwiftUI
  updated last would win.
- **The bar stays where the video is.** With **Show Controls on Video** on, pages without a watch
  video drop the bottom bar; while a video is in the bar they keep it.
- **Handoffs from the bar:**
  - Opening the same video's watch page (or uncovering it with Back) docks the video inline.
  - Opening another video plays it on its own watch page, as before.
  - Skipping, autoplay and a refresh keep the video in the bar.
  - Picture in Picture moves it to the floating window, whose pop-in button returns it to the
    watch page.
  - Full view uses the floating window's full screen, and leaving full screen returns the video to
    its watch page. Main-window full view (ADR-0066) belongs to the watch page.
  - Switching to YouTube Music pauses the video in the bar, as it pauses one on the watch page; the
    bar leaves the screen with YouTube.
  - Close Video stops playback, which records the watch as closing the floating window does.
- **Tour.** A new step at the slot (`TourAnchor.playerBarVideo`, revision 1.7.0) shows the first
  time the slot is on screen and names the setting. People who chose Pop Out or Stop never see the
  slot, so the step waits for them.

## Consequences

- Most people, who never touched the old toggle, stop seeing the floating window after an update.
  Anyone who wants it back picks Pop Out in Settings; the tour step says where.
- The web view gets as small as 71 × 40 points. YouTube's automatic quality follows the player's
  size, so a video in the bar may drop to a low resolution and take a few seconds to sharpen after
  going back to its page; a quality chosen in the bar's menu stays.
- The bar's leading side is 6 points wider than with the thumbnail it replaces. In the smallest
  main window (640 points) the standard layout still fits without dropping its leading items; the
  title steps aside there as it already did below 736 points, and the slot stays.
- A test pins the slot's geometry, the bar width it needs, the handoffs and the migration
  (`YouTubePlayerBarDockTests`, `SettingsManagerTests`).

## Update (1.8.0)

The slot lost its hover controls: a click on it is the only action, as on a phone's mini player.
The two others are player bar items. **Picture in Picture** already popped the video out, and a
new **Close Video** item (`YouTubePlayerBarItem.closeVideo`, in Panels and Windows, off the
standard layout) stops it. Close Video shows wherever the video plays except its own watch page,
where leaving the page is how a video stops or shrinks. It can also sit in the video settings
menu. The slot's tour step gained a line about adding it, with revision 1.8.0.

## Update (1.11.0): the move between the page and the bar

The video now moves between the watch page and the bar's slot, both ways, instead of appearing in the other place: one short move of 0.38 s, the iPad's length, the video playing as it goes (the user's answer, "Да, страница и бар", 2026-12-14). The pop-out window and full view are unchanged.

- **It flies in an overlay at the root of the main window** (`YouTubeWatchSurfaceFlightOverlay`, on `MainWindow`'s body), which SwiftUI draws above the pages and the bar. Three things that don't work were tried first, on 2026-12-15: scaling the arriving slot (the bar's glass clips it), an AppKit view added on the window's content view (it draws under SwiftUI's own layers), and a Core Animation transform on that view's layer (dropped at once on a layer AppKit manages).
- **The web view keeps its size on the way.** Its host in the overlay (`YouTubeWatchSurfaceFlightHost`) keeps its bounds at the size the video left with, so AppKit scales the video to each frame and WebKit lays nothing out until it lands; then the container takes it at its own size, with the redraw cover as before. Coming out of the bar, the small picture is scaled up for the move and is soft until it lands.
- **The display link drives it**, one step a frame, and stops the frame it lands; nothing runs with no move in flight. Measured in a debug build on a 60 Hz display: the step itself takes under 0.1 ms, frames 16.7 ms apart, at most one dropped frame per move.
- **Only between the page and the bar, in the main window** (`YouTubeWatchContainerView.movesBetween`): one page's bar to the next page's, or one watch page to another, still shows the video in place, and a window without the overlay (the pop-out) never moves it. With Reduce Motion the video shows in its new place at once.
- **A claim for another container mid-move wins**: the video goes there at once and the overlay is cleared. If the overlay's host hasn't shown within 250 ms, the video lands without moving.
