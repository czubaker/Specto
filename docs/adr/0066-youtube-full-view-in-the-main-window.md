# ADR-0066: YouTube full view is the main window's full screen

## Status

Accepted.

## Context

Full view (the player bar's full view button, `F`, or a double click on the video) popped the
video out to the floating window and, 250 ms later, made that window full screen. Problems:

- **A full screen main window broke it.** When the main window was already full screen (the green
  button), the floating window's full screen request failed, and the video stayed in the floating
  window as Picture in Picture.
- **It was only the video.** The watch page (title, channel, description, comments, related videos)
  and the toolbar (tabs, notifications, search, account) were out of reach until full view closed.
  On youtube.com, scrolling a full screen video brings the page up from below.
- **Escape didn't leave it.**
- **Two kinds of full screen.** The green button gave a full screen window with the usual page;
  full view gave a video-only full screen. The maintainer wanted one full screen that behaves like
  full view.

## Decision

- **One full screen: the main window's.** The green button, View → Enter Full Screen, the full view
  button, `F` and a double click all toggle the main window's full screen. While the video plays in
  the floating window, full view still makes that window full screen, as before.
- **The watch page lays out for it.** While its window is full screen and it shows the playing
  video, the watch page lays out as full view:
  - the video fills the screen (its height comes from the scroll view, with black around a video of
    another shape);
  - the rest of the page follows below it in the same scroll view, and scrolling brings it up;
  - the page's scroller is hidden.

  `YouTubeFullView` follows the window's full screen notifications. The layout changes as the
  window starts to grow or shrink, so the full screen animation carries it. The change itself isn't
  animated: SwiftUI then animated the window's size against AppKit's animation, and leaving full
  screen crashed with an AppKit layout exception. Other pages in a full screen window look as they
  always do.
- **Controls on the video.** Full view puts the player bar on the video, as **Show Controls on
  Video** does. It fades out with the cursor after a few idle seconds of playback, comes back when
  the pointer moves or a key is pressed, and stays while the video is paused. The bar belongs to the
  screen, not the video: it stays at the bottom of the screen as the page scrolls up under it, by
  the same rules. Handing it from the video to the window's own bar once the video scrolled away
  made it jump.
- **The toolbar follows the same rule.** While the video plays, the window hides its toolbar.
  While the pointer is at the top of the window's screen, where macOS brings down the menu bar and
  the traffic lights, the toolbar shows, and it hides again when the pointer moves more than 90
  points down. While the video is paused, it stays, like the player bar.
  - SwiftUI's `windowToolbarFullScreenVisibility(.onHover)` and AppKit's `autoHideToolbar`
    presentation option had no effect on this window. So `YouTubeFullView` follows the pointer
    itself, ten times a second, only during full view, and only on the window's own screen: a
    pointer on a display above counts as "above the top" too.
  - The traffic lights and the menu bar are macOS's in full screen: they come down at the top edge.
  - The toolbar is shown and hidden with AppKit's `NSToolbar.isVisible`: SwiftUI's toolbar
    visibility, once hidden in full screen, didn't bring it back. AppKit puts the toolbar back as it
    was when a full screen transition started, so `YouTubeFullView` sets it again when the
    transition ends.
  - It changes the toolbar only then, never during a transition. A double click on a playing video
    used to hide the toolbar as the window started going into full screen. After that, the toolbar
    came back blurred every time: its tab titles and symbols, not its glass.
- **Leaving.** `Esc` leaves full screen, unless a text field has focus. So do the full view button,
  `F`, a double click, the green button and the View menu. Picture in Picture and leaving the watch
  page keep the window full screen, with the usual page. `Esc` or the button pressed while the
  window is still going into full screen takes it out once it's there, since AppKit ignores a
  toggle mid-transition. A transition that hasn't finished after three seconds (AppKit reports a
  failed one only to the window's delegate, which is SwiftUI's) goes by the window's own state.

## Consequences

- The PiP-instead-of-full-screen bug can't happen for the watch page: nothing is moved to another
  window.
- Full view and the window's full screen can't disagree: they're the same state.
- The pointer check runs ten times a second during full view. It reads the pointer's position and
  changes state only at the top edge.
- The floating window keeps its own full screen, without the page below or the toolbar: it has
  neither.
