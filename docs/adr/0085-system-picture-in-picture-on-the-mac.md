# ADR-0085: The system's Picture in Picture on the Mac, and a pinned window on every desktop

## Status

Accepted on 2026-12-17, at the user's word ("давай сделаем, чтобы были обе", "Да, делай"). Seen on screen in a debug build, as Guest; the pull request lists what was and wasn't seen.

## Context

- Right-clicking a playing YouTube video showed WebKit's "Enter Picture in Picture" greyed out. On macOS, WebKit leaves Picture in Picture off unless the app turns it on, and `WKPreferences` has no public property for it there (iOS has `allowsPictureInPictureMediaPlayback` on the configuration).
- Specto's own pop-out (`YouTubeVideoWindowController`, the bar's "Picture in Picture" button) is a normal window: it stays on the Space it was opened on, and Float on Top only raises its level. The user wants a video that stays on screen whatever desktop they swipe to, and wants both: the system's window and Specto's.
- With Picture in Picture turned on, WebKit marked the video as in Picture in Picture (its page showed "This video is playing in picture in picture") but no window opened, and `requestPictureInPicture()` never settled. The same code in an unsandboxed test app opened the system's window; signed with only `app-sandbox` and `network.client`, the test app failed the same way as Specto. The App Sandbox blocks WebKit from reaching the system's Picture in Picture agent, and logs no denial for it.

## Decision

1. **Turn on the system's Picture in Picture for YouTube's web view.** `YouTubeWatchWebView` calls the private `WKPreferences` setter `_setAllowsPictureInPictureMediaPlayback:` with `true`, only when `responds(to:)` says it exists. A macOS without it keeps the item grey and Specto's command disabled; nothing else changes. YouTube Music's web view doesn't get it.
2. **Let the sandbox reach the agent.** `Specto.entitlements` adds `com.apple.PIPAgent` to `temporary-exception.mach-lookup.global-name`, next to Sparkle's two services. With it, the sandboxed test app and Specto open the system's window and exit it cleanly. `Scripts/verify-release-app.sh` fails a release that lacks it.
3. **A command of Specto's.** View › Enter Picture in Picture and the same item in the player bar's video settings menu (Exit Picture in Picture while in it) call the page's `requestPictureInPicture()` or `document.exitPictureInPicture()` through `callAsyncJavaScript`, which WebKit runs as a user gesture. No shortcut. Disabled while nothing plays, while the page loads or is unloaded, in Full View, and for a short in the Shorts feed.
4. **The player knows.** A user script listens on the document, in the capture phase, for `enterpictureinpicture`, `leavepictureinpicture` and `webkitpresentationmodechanged`, and posts the change to the `youtubePlayer` handler. `YouTubePlayerService.isInSystemPictureInPicture` holds it; an enter from an old document is refused by its document generation, and a new video starts outside it.
5. **While in the system's window:**
   - Leaving the video's page neither shrinks, pops out nor stops it. The web view moves into the player bar's slot without the page-to-bar flight, and the slot shows a Picture in Picture mark; clicking it brings the video back. A web view outside every window gets no page events, so the slot keeps it in one.
   - The paused-page unloader and the source switch leave it alone.
6. **Only one of the two at a time.** Entering the system's window from Specto's pop-out docks the video first, so the pop-out closes. Pop Out to a Window takes the video out of the system's window first.
7. **Coming back.** The video comes back to its page if that page is still open, otherwise to the player bar. YouTube's page pauses its video as it leaves the system's window (WebKit alone doesn't, measured in the test app), so a video that was playing there is resumed once, half a second later; one paused there stays paused.
8. **Specto's pop-out on every desktop when pinned.** With Float on Top on, the pop-out joins all Spaces: `collectionBehavior` gains `.canJoinAllSpaces` and `.fullScreenAuxiliary` and drops `.fullScreenPrimary` and `.moveToActiveSpace`, at its floating level. Turning the pin off restores the normal behaviour. Public API only. `.fullScreenAuxiliary` lets it share a full-screen Space, but a regular app's floating-level window may still not show over another app's full-screen window; that would take a higher level or a nonactivating panel, and wasn't seen either way. For a video over a full-screen app, the system's Picture in Picture is the one that does it.
9. **Names.** Specto's pop-out is "Pop Out to a Window" everywhere on the Mac (button, menu, customization), so "Picture in Picture" means the system's window. The mobile apps keep their names.

## Consequences

- **Cost.** One user script per document, three capture-phase listeners that run only when a video's presentation changes, and a message then. Nothing runs or polls while Picture in Picture isn't used. The entitlement adds one mach-lookup exception.
- **Private API.** The preference setter is WebKit SPI, guarded by `responds(to:)`. Releases are ad-hoc signed and not on the App Store; if Specto ever goes there, this has to be revisited. The mach-lookup exception is a temporary exception, the same kind Sparkle already needs.
- **Ads, live streams.** YouTube plays an ad and a live stream in the same `<video>` element, so the system's window shows whatever that element plays. Not seen on screen.
- **Next video, autoplay.** A new video loads a new page, whose element starts outside the system's window, so Picture in Picture ends with it. Not seen on screen.
- **Shorts.** The command is disabled for a short in the Shorts feed, whose player moves between pages; WebKit's right-click item there is WebKit's own.
- **A pinned pop-out isn't a full-screen window.** `.fullScreenPrimary` and `.fullScreenAuxiliary` exclude each other, so the pinned window's green button zooms. Full View unpins the behaviour on entry and restores it on exit.
