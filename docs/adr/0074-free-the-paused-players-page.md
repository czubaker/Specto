# ADR-0074: Free the paused player's page while the other one plays

## Status

Accepted.

## Context

Specto keeps two playback pages alive: YouTube Music's (`SingletonPlayerWebView`, about 315 MB with
its WebKit helpers) and YouTube's watch page (`YouTubeWatchWebView`, about 630 MB, 2% CPU and 66
wakeups a second while paused). Only one of them plays at a time (`PlaybackArbiter`), but the
paused one stays loaded, so music playing next to a paused video costs about 1.26 GB. Most of the
time the paused page isn't coming back soon: people who switch from a video to music tend to keep
listening.

## Decision

- **Free the paused page after three minutes.** `PausedPlayerUnloader` (created in `SpectoApp`)
  watches both players. Once one plays and the other is paused with a page it may free, a
  countdown starts; after 180 seconds of that, uninterrupted, it tears the paused page down. The
  other player pausing, either one changing state, or the paused page becoming one it may not free
  restarts the countdown. A 30-second check runs only while something plays, so the page goes
  without waiting for another event, and nothing runs when both are paused.
- **Only a page nobody can see, in a state worth keeping.**
  - A video isn't freed in the floating window, or while its page or the player bar's slot
    (ADR-0073) is in a visible window. Moving to YouTube Music takes the YouTube views out of the
    window, so a paused video normally qualifies there.
  - Music isn't freed while its video mode is showing, on AirPlay, during an ad, a load, a pending
    queue advance, an interruption that will resume, or a session restore.
  - Neither is freed while it's loading, playing or waiting for play to take.
- **The paused state stays in the UI.** Title, artwork, position and duration stay as they were;
  the player bar's slot shows the video's thumbnail instead of the empty web view.
- **Music comes back through the account-switch path.** Freeing the page records the song and
  position as a deferred restore (`pendingPlayVideoId`, `pendingRestoredSeek`,
  `isPendingRestoredLoadDeferred`, `shouldForcePendingRestoredLoad`) and sets
  `isPlaybackPageUnloaded`. While both hold, the persistent player and the mini player don't mount
  a web view, a `PersistentPlayerView` that SwiftUI updates before its host drops it doesn't get
  one either, and the home preload is held back. Pressing play loads the song at the saved position
  exactly as after an account switch.
- **Video comes back through the deferred paused reload.** Freeing the page stores the video and
  position in the marker a paused identity switch already uses
  (`pendingPausedIdentityReloadVideoId` and its resume time) and sets `isPageUnloaded`.
  - Pressing play reloads the video at that position and plays, as resuming after an identity
    switch does. A seek while it's freed moves the saved position.
  - Opening the video's page again, popping it out to the floating window, or showing the hidden
    or minimized window its page is in, reloads it **paused**. A page's host in a hidden window
    waits for the window's occlusion change, since showing a window updates no SwiftUI state. The
    document starts at volume 0 (`installsSilentDocuments`), the explicit pause intent pauses the
    page's autoplay, and the seek bar holds the saved position until the page reaches it. Play
    gives the page its volume back, at the latest level set; a volume change before then waits for
    play.
  - In the player bar's slot a freed video shows its thumbnail; it loads again only on play.
  - With the Lighter Video Player on (ADR-0075), a freed video comes back on the page the
    session picks: its embed page, or its watch page if the embed refused it. Either way it starts
    at the saved position. An embed that falls back to the watch page while the freed video
    reloads for display keeps that reload silent.
- **No setting.** The delay is fixed, and freeing a page barely shows, so there is no tour step.

## Consequences

- Music next to a video paused for three minutes, and the other way round, uses one page's memory
  instead of two. Measured numbers are in the pull request.
- Coming back costs a page load: a few seconds before a freed song or video plays, and the video's
  page loads again when it's opened.
- Music's video mode opened on a freed song shows an empty page until play, as it already does
  after a relaunch or an account switch, since the song waits as a deferred restore.
- Tests cover the countdown, the guards for each surface location, both restore paths
  (`PausedPlayerUnloaderTests`), and the wait for a hidden window (`YouTubeWatchSurfaceOwnershipTests`).
