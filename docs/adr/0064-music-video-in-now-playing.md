# ADR-0064: The music video in the full screen player

## Status

Accepted.

## Context

YouTube Music's tracks with an official music video could only show it in the floating video
window (`showVideo`, `VideoWindowController`). The full screen player (`FullScreenPlayerView`),
which clicking the track title opens, showed the artwork even then. The maintainer wanted the clip
there, with the lyrics or the queue beside it.

There is one player: `SingletonPlayerWebView`, a single WebKit page. Its video mode (CSS that leaves
only the video, and the page's own Song/Video switch set to video) works in whatever view holds the
page. Up to now, three views took turns holding it: the hidden 1×1 `PersistentPlayerView` in the
main window, the mini player, and the video window.

## Decision

- The full screen player shows the video in place of the artwork when the track has one (the
  page's Song/Video switch, or `musicVideoType == .omv`). It hosts the same page in a
  `VideoWebViewContainer`, 16:9, with clicks blocked so the page can't be paused behind the
  controls' back. Beside lyrics or the queue, its column takes 58% of the width instead of half.
- A Video button joins Lyrics and Queue at the bottom right. Its state,
  `PlayerService.prefersVideoInNowPlaying`, is saved and on by default.
- `PlayerService.isNowPlayingVideoVisible` decides. It holds while the full screen player is open
  in YouTube Music mode, video is preferred, and neither the video window nor the mini player holds
  the page. While it holds, `MainWindow` unmounts the hidden player, as it does for the video
  window.
- Hand-offs between views that show video are guarded so the last one leaving doesn't undo the
  newest one:
  - `VideoWebViewContainer.dismantleNSView` returns the page to hidden mode only if no other video
    container has taken it.
  - `VideoWindowController` returns it to hidden mode only if the page is still in its window.
- Video detection is unreliable once video mode hides the page: the Song/Video switch goes away,
  and switching to video can report a track change. So a shown video is held, with the video
  window's three-second grace period, until a confirmed track change. Then the new track decides:
  its video if it has one, its artwork if not.

### Window chrome

These changes cover the whole full screen player, not only the video:

- **Traffic lights.** `.toolbar(.hidden, for: .windowToolbar)` hid the window's traffic lights
  along with the toolbar. The toolbar now stays, clear, with a single invisible item
  (`FullScreenPlayerToolbarSpacer`). With no items it would shrink and lift the traffic lights, so
  the item keeps them where they are on every other page.
- **Top capsules.** The close capsule and the volume capsule center on the traffic lights. The
  close capsule sits as far past them as they are apart. `TrafficLightsReader` reads where the
  traffic lights are, since their place differs between macOS versions.
- **Volume slider.** It sits in the strip where AppKit starts a window drag, so dragging it moved
  the window too. `WindowMoveBlocker` makes the window unmovable while the pointer is over the
  volume capsule.
- **Video size.** `VideoContainerView` sizes the page to itself on every frame change. Autoresizing
  alone left the page at its first size when a layout change resized the video.

## Consequences

- The video window and the full screen player never show the video at once. With the video window
  open, the full screen player shows artwork until its Video button brings the video over.
- Only tracks that YouTube Music can switch to video show one. A song whose video is another
  upload, outside the Song/Video switch, still shows its artwork.
- A 4:3 video beside the lyrics shows the window's backdrop in its left letterbox bar instead of
  black. Traces show the page laid out correctly (the video and its black background fill the web
  view), with no inset or clipping in the view hierarchy. The bar is drawn black in the other
  layout, so this looks like a WebKit compositing quirk. It's left open. A related strip above the
  video in the video window predates this change.
