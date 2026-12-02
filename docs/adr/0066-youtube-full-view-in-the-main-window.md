# ADR-0066: YouTube full view in the main window

## Status

Accepted.

## Context

Full view (the player bar's full view button, `F`, or a double click on the video) popped the
video out to the floating window and, 250 ms later, made that window full screen. Three problems
came with it:

- **A full screen main window broke it.** When the main window was already full screen (the green
  button), the floating window's full screen request failed, and the video stayed in the floating
  window as Picture in Picture.
- **It was only the video.** The watch page (title, channel, description, comments, related videos)
  and the toolbar (tabs, notifications, search, account) were out of reach until full view closed.
  On youtube.com, scrolling a full screen video brings the page up from below.
- **Escape didn't leave it.**

## Decision

- **Full view is the main window's own full screen.** `YouTubeFullView` puts the main window in
  full screen, or uses it as it is when the user already made it full screen. It knows the window
  from the watch page that shows the playing video. While the video plays in the floating window,
  full view still makes that window full screen, as before.
- **The watch page lays out for full view.** The video fills the screen (its height comes from the
  scroll view, with black around a video of another shape), and the rest of the page follows below
  it in the same scroll view. Scrolling brings it up. The page's scroller is hidden.
- **Controls on the video.** Full view puts the player bar on the video, as **Show Controls on
  Video** does. It fades out with the cursor after a few idle seconds of playback, and comes back
  when the pointer moves or a key is pressed. Scrolled down to the page, the bar goes back to the
  bottom of the window.
- **The toolbar comes down from the top.** The window hides its toolbar in full view. While the
  pointer is at the top of the window's screen, where macOS brings down the menu bar and the
  traffic lights, the toolbar shows, and it hides again when the pointer moves more than 90 points
  down. SwiftUI's `windowToolbarFullScreenVisibility(.onHover)` and AppKit's `autoHideToolbar`
  presentation option had no effect on this window, so `YouTubeFullView` follows the pointer
  itself, ten times a second, and only while full view is on.
- **Leaving full view.** `Esc` leaves it, unless a text field has focus. So do the full view button,
  `F` and a double click again, leaving the watch page, Picture in Picture, and the window's own
  exit from full screen. A window that full view made full screen leaves full screen with it; a
  window the user made full screen stays full screen.

## Consequences

- The PiP-instead-of-full-screen bug can't happen for the watch page: nothing is moved to another
  window.
- The pointer check runs ten times a second during full view. It reads the pointer's position and
  changes state only at the top edge.
- The floating window keeps its own full screen, without the page below or the toolbar: it has
  neither.
