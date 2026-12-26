# YouTube Mode (Source Toggle)

Specto can present two parallel experiences over the same Google login: the
YouTube Music client (default) and a native client for regular YouTube.
The toolbar's button to the other source, beside Search (♪ on the YouTube
side, ▶ on the YouTube Music side, shown when the app shows both), the account
menu, and View → Switch to… (⇧⌘Y) flip between them. This document covers the YouTube side's
architecture; the music side is documented in [architecture.md](architecture.md)
and [playback.md](playback.md).

## Design Rules

- **The music experience is untouched.** Everything YouTube-side is
  parallel: its own client, models, parsers, player service, and WebView.
  The only shared player file modified is `NowPlayingManager` (guarded,
  additive media-key routing).
- **One audio source at a time.** `PlaybackArbiter` pauses music when a
  video starts and pauses video when music starts. Media keys route to
  whichever source played last.
- **Source switches preserve state.** Toggling to Music pauses a docked
  video in place and keeps the YouTube navigation intact for restore;
  music keeps playing while browsing YouTube until a video starts.
- **Product data uses APIs, not the playback WebView.** The regular YouTube
  WebView remains responsible for DRM playback. Optional watch-page features
  such as Ask Gemini must use `YouTubeClient`, strict response parsing, and
  account/lifecycle fences rather than DOM automation.
- **Undocumented surfaces fail closed.** HTTP success is not enough to enable a
  rollout-fragile feature. Ask Gemini remains hidden until a redacted parity run
  proves an eligible signed-in primary-account request profile.

## Layer Map

| Layer | Music | YouTube |
|-------|-------|---------|
| API client | `YTMusicClient` (WEB_REMIX, music.youtube.com) | `YouTubeClient` (WEB, www.youtube.com) |
| Protocol | `YTMusicClientProtocol` | `YouTubeClientProtocol` |
| Models | Song/Album/Artist/Playlist | `YouTubeVideo`/`YouTubeChannel`/`YouTubePlaylist` |
| Parsers | `Services/API/Parsers/` | `Services/API/Parsers/YouTube/` |
| Ask safety core | — | `YouTubeAskCore` (Foundation-only wire decoding, strict parsing, sanitization, and request bodies) |
| Playback WebView | `SingletonPlayerWebView` | `YouTubeWatchWebView` |
| Player service | `PlayerService` | `YouTubePlayerService` |
| Floating window | `VideoWindowController` | `YouTubeVideoWindowController` |
| Navigation | `NavigationItem` tabs in `MainWindowToolbar` | `YouTubeNavigationItem` tabs in `MainWindowToolbar` |
| View models | MainWindow `@State` caches | `YouTubeViewModelStore` |

Shared/reused: `WebKitManager` (cookies/auth), `AuthService` + LoginSheet,
`APICache` (keys prefixed `yt:`), `RetryPolicy`, `YTMusicError`,
`ImageCache`/`CachedAsyncImage`, `SettingsManager`, `PlayerBar` (still
controls music while browsing YouTube), shared view components, and
`InnerTubeSupport` (pure SAPISIDHASH helper).

## API Client

`YouTubeClient` mirrors `YTMusicClient`'s request scaffolding by design
(deliberate duplication — see the ADR). The critical differences:

- **Origin**: SAPISIDHASH input and `Origin`/`Referer`/`X-Origin` headers
  must all be `https://www.youtube.com`. A music-origin hash silently 401s.
- **Context**: `clientName: "WEB"` (not `WEB_REMIX`).
- **No API key**, as in `YTMusicClient`: the `key=` query parameter is no
  longer required by InnerTube (confirmed June 2026).

Ask Gemini is an isolated optional path rather than a change to generic YouTube
requests. `getWatchPage(videoId:)` parses normal watch data and an optional Ask
bootstrap from the same `next` response. High-level conversation operations use
an Ask-specific bounded, same-origin, no-cache, no-automatic-retry transport and
expose only sanitized text plus local IDs to UI code. Opaque server commands stay
inside memory-bound domain values. A read-only watch bootstrap may retry once
when an account-scope publication resets the client after parsing; `get_panel`
and suggestion submissions are never retried automatically. See
[ADR-0032](adr/0032-youtube-ask-gemini.md).

### Endpoints

| Surface | Request |
|---------|---------|
| Home feed | `browse` `FEwhat_to_watch` |
| Explore | `browse` `FE{gaming,news,sports,live,fashion,learning}_destination` |
| Subscriptions feed | `browse` `FEsubscriptions` |
| Subscribed channels | `guide` (scoped to `guideSubscriptionsSectionRenderer`) |
| History | `browse` `FEhistory` |
| Watch Later / Liked | `browse` `VLWL` / `VLLL` (playlist page) |
| User playlists | `browse` `FEplaylist_aggregation` |
| Channel page (header, Home, tabs) | `browse` `UC{channelId}`; tabs are `twoColumnBrowseResultsRenderer.tabs[].tabRenderer`, told apart by the `/videos`, `/shorts`, `/streams`, `/playlists` (also `/podcasts`, `/releases`, `/courses`) suffix of `endpoint.commandMetadata.webCommandMetadata.url` |
| Channel tab | `browse` `UC{channelId}` + the tab's `endpoint.browseEndpoint.params`; a `richGridRenderer` (or section list for playlists) ending in a `continuationItemRenderer` |
| Channel tab sort (Latest / Popular / Oldest) | `browse` continuation with a chip's `chipViewModel.tapCommand.innertubeCommand.continuationCommand.token` from the grid header's `chipBarViewModel`; answered with `reloadContinuationItemsCommand` (chips, then items) |
| Channel tab filter (Members only / Public) | On a channel that offers filters the `chipBarViewModel` is laid out differently: the sorts sit in one drop-down chip (`tapCommand.innertubeCommand.showSheetCommand`, a `listItemViewModel` per sort with `isSelected` and a `continuationCommand.token`), and each filter is a chip with `selected` and its own token. A filter's token makes the change its chip offers, so the selected filter's token takes it off. Answered like a sort |
| Channel tab next page | `browse` continuation from the last `continuationItemRenderer`; answered with `appendContinuationItemsAction` |
| Search | `search` (+`params` filters: videos `EgIQAQ==`, channels `EgIQAg==`, playlists `EgIQAw==`) |
| Watch metadata + related | `next` |
| Watch chapters | `next` (`playerOverlays…multiMarkersPlayerBarRenderer.markersMap[].value.chapters[]`) |
| Ask eligibility/bootstrap | The existing watch `next` response, parsed only from confirmed YouChat structures |
| Ask panel + server-issued chips | `get_panel` using the explicitly selected fixed WEB request profile |
| Like / unlike | `like/like`, `like/dislike`, `like/removelike` |
| Subscribe | `subscription/subscribe` / `subscription/unsubscribe` |
| Watch Later edit | `browse/edit_playlist` (playlistId `WL`) |
| Save dialog (Add to Playlist) | `playlist/get_add_to_playlist`, then `browse/edit_playlist` with the chosen playlistId (`ACTION_ADD_VIDEO`, or `ACTION_REMOVE_VIDEO_BY_VIDEO_ID` for a checked one) |
| Recommendation feedback | `feedback` with the `feedbackToken` from a lockup's Not interested / Don't recommend channel menu entry |
| Search history | Cookie-authenticated `GET /complete/search` with `tok` from `ytcfg.SBOX_SETTINGS.PSUGGEST_TOKEN` (not InnerTube) |

Note: YouTube retired the Trending feed (`FEtrending` → HTTP 400); the
Explore surface uses the destination feeds that replaced it.

### Renderer Generations

YouTube is mid-migration between renderer generations (June 2026):

- Search videos/channels: legacy `videoRenderer` / `channelRenderer`
- Watch-next, channel pages, playlists, playlist search: `lockupViewModel`
- Destination feeds: `videoRenderer` inside `richItemRenderer`; the Gaming
  destination's shelves (`horizontalCardListRenderer`) serve
  `videoCardRenderer` (signed out, December 2026)

A `videoCardRenderer` has its own fields: the channel is in `bylineText`
(a run with a `browseEndpoint`), and views and date come as one line in
`metadataText`, `"196M views · 1 year ago"` (`"1.3M views · Streamed 5 months
ago"` for a past stream). It has no `ownerText`, `shortBylineText`,
`viewCountText` or `publishedTimeText`.

`YouTubeItemParser` handles all of them; `YouTubeFeedParser.collect`
walks responses recursively so container reshuffles don't break feeds.
Use `swift run api-explorer --youtube browse <id>` to inspect live
responses — the renderer histogram in its output shows what a surface
currently serves.

### Ask Gemini Activation Gate

Current `get_panel` replies arrive through a singular list-mutation command.
Specto accepts text and follow-up chips only from the confirmed inserted
`youChatItemViewModel` contents, while generated result/link objects remain
non-interactive and undisplayed.

Opening the watch-page toolbar panel may prepare an initial panel, but it
never generates an answer until the user selects a server-issued suggestion or
submits free text. Free text is exposed only when the canonical
eligible `next` panel or its prompt-free initial `get_panel` materialization
supplies the exact validated `sendUserQueryCommand`. The client uses the `next`
command when present and otherwise prepares the exact server-issued panel
continuation; it never synthesizes or merges capabilities. Submission uses
`get_panel`, not `streaming_panel`. Each conversation revision may consume one
chip or free-text action; successful responses advance the revision and keep the
validated composer available unless YouTube supplies a replacement. Follow-up
chips remain server-issued, and any uncertain failure requires New Chat. Visible labels and
answers are sanitized but not localized by Specto. Assistant messages render
native Markdown blocks and inline emphasis; link destinations are stripped and
never become interactive.

Production activation uses the fixed WEB request profile selected on July 30,
2026. Eligibility remains account- and video-scoped: signed-out, guest, brand,
identity-mismatched, malformed, and unsupported responses omit the panel. A
validated direct chip remains usable even when unrelated panel-bootstrap
continuations are ambiguous; Specto never guesses or replays those panel commands.
The
[API discovery record](api-discovery.md#youtube-ask-gemini--youchat-investigation-2026-07-27)
is the wire-level source of truth; this document records only the product and
architecture boundary. See also [ADR-0032](adr/0032-youtube-ask-gemini.md).

## Player Bar

The bottom Liquid Glass bar adapts to the active source. In YouTube mode
(`YouTubePlayerBar`, visually identical to the music `PlayerBar`):

- The center shows the video thumbnail, title, and channel · views, with
  the same hover-to-seek behavior.
- Player bar transport buttons seek 30 seconds back/forward within the
  current video.
- Actions: like/dislike, Watch Later, AirPlay (video picker), closed
  captions menu (player tracks + Off), a settings menu (audio track for
  dubbed videos, playback speed, and quality), full view, and picture in
  picture (pop out / pop in; hidden in fullscreen). When chapters are available,
  their break points are drawn directly into the progress bar as Liquid
  Glass-style seams with a material fallback; hovering or dragging near a break
  highlights it as a small glass bead, temporarily shows the chapter name/time
  in the player metadata title area, and release-near-chapter scrubs snap to
  that chapter.
- View → Customize Player Bar… (also in the account menu and the bar's
  context menu) arranges the bar Finder-style: buttons drag between the bar
  and the gear menu; the thumbnail, avatar, and details blocks go on the
  bar's sides. The toolbar is fixed (ADR-0052); the sheet's Tabs page orders
  and turns on the toolbar's tabs. Beyond the standard items, the
  palette offers skip buttons for 5, 10, 15, and 60 seconds each way
  (alongside the standard 30), Previous Video and Next Video (as the media
  keys), Share (the video's YouTube link, Copy Link first), a Small Subscribe
  Button (an icon the size of the bar's other buttons), Queue, and Sleep
  Timer. Item Options under the bar preview picks the two lines of each
  details block on the bar; Restore Defaults brings back the standard bar.
- A video card's context menu has Play Next and Add to Queue; the queue plays
  before related videos when one ends or Next is pressed, and the Queue item
  shows it beside the page.
- No shuffle/repeat — those are music concepts. Chapters use a
  horizontal scroller with chevron paging controls on the watch page; the shelf
  hugs the cards, and the Chapters header collapses it.

Every navigable YouTube view carries its own bar inset, inside the
navigation stack (an inset on the root page doesn't reach pushed pages, so
one bar is on screen); the music side has one bar around its stacks instead
(ADR-0054). The watch page attaches its own inset so it can hide it. The bar
shows once a video plays or is queued, and hides while the video plays in
the pop-out window, which carries its own bar, unless that window is in the
Dock.

### Controls on Video

**Show Controls on Video** (Settings → YouTube → Player Controls, default
off) overlays the same `YouTubePlayerBar` on the docked watch-page video,
like a regular video player. It appears when the pointer moves over the
video or a key is pressed (outside text fields), and fades out (hiding the
cursor) after 3 idle seconds of playback. It stays up while paused, while
the pointer rests on the bar, while a captions/quality menu opened from the
bar or the volume capsule is open, while VoiceOver is running, and after
`Tab` with Keyboard Navigation on (focus may be in the bar) until the
pointer moves again. `YouTubeInlineControlsVisibility` holds the policy.

On the watch page, exactly one bar is shown at a time. The controls move
onto the video only while the strip at its bottom edge, where they sit,
is fully inside the scroll view. The bottom bar takes them back when the
user scrolls past the video (comments, related), when a tall video in a
wide window leaves its bottom edge below the fold, while Ask Gemini is
open (it disables and covers the page), or when the video moves to the
pop-out window, which keeps its own hover chrome.

Pages without a watch video of their own (Home, Search, Explore,
Subscriptions, the library sections, channels, playlists) drop the bottom
bar entirely (`youtubePagePlayerBarInset()`) because they never host a
docked video: opening a video pushes the watch page, and a video still
playing when the user leaves it moves to the pop-out window, which carries
its own controls. Shorts keeps
the bar because its vertical pager has no controls of its own. Music is
unaffected.

## Playback

Playback uses a second singleton WebView (`YouTubeWatchWebView`) that
loads `www.youtube.com/watch?v={id}`. Two user scripts run on every watch
page:

1. **Observer script** — posts to the `youtubePlayer` message handler:
   - `STATE_UPDATE` (1 Hz + media events): `isPlaying`, `progress`,
     `duration`, `videoId`, `title`, `isAd`
   - `VIDEO_ENDED` on natural completion
   It also enforces the Specto volume target (`window.__spectoTargetVolume`)
   and disables YouTube's autonav toggle so Specto stays in control.
2. **Extraction script** — hides all page chrome with an ancestor-chain
   visibility approach (same pattern as the music video mode, see
   [video.md](video.md)): everything is `visibility: hidden` except the
   `.specto-visible` chain from `#movie_player video` to the root, enforced
   for a few frames at the start and again whenever a page change breaks it.
   Defines `window.__spectoExtractVideo()` so `didFinish` can re-run it on
   cached loads.

Captions and quality are driven through the `movie_player` API
(`getOption('captions','tracklist')`, `setPlaybackQualityRange`), fetched
with retries once playback starts; the caption overlay is whitelisted in
the extraction CSS and pinned to the bottom. Audio is force-unmuted
whenever Specto's volume target is audible (YouTube persists its own mute
state). A document-start blackout stylesheet keeps loads black until the
extraction chain reveals the video.

Audio tracks and playback speed use the same API:
`getAvailableAudioTracks()` / `setAudioTrack()`, matched by
`getLanguageInfo().id`, and `getAvailablePlaybackRates()` /
`setPlaybackRate()`. The chosen speed is kept for the session and re-applied
when each video's options load.

### Lighter Video Player

Settings → YouTube → **Lighter Video Player (Experimental)**, off by default,
loads `www.youtube.com/embed/{id}` instead of the watch page (ADR-0075). The
embed page has the same `#movie_player` and player API, so the scripts above
work on it unchanged, and it needs about half the memory and starts about
0.5 s sooner. `YouTubeEmbedPlayer` builds the URL (bare player:
`controls=0&rel=0&iv_load_policy=3&disablekb=1&fs=0`, plus `v=` for the ad
detection) and the request, which carries the Referer
`https://com.czubaker.specto/`: without it every embed fails with Error 153.
An embed always loads through `WKWebView.load(_:)`, never `location.replace`,
so the Referer survives.

A document-start script (a no-op off `/embed/`) reports refusals as
`EMBED_ERROR`, read from `ytcfg PLAYER_VARS.embedded_player_response`'s
`previewPlayabilityStatus`, the player's playability status, the error screen
or `onError`. Specto then loads the watch page instead and keeps that video on
it for the session (`YouTubeEmbedSession`). A 12 s watchdog does the same for
an embed with no ready media.

### Surface Placement

The extracted surface lives in exactly one place at a time, tracked by
`YouTubePlayerService.surfaceLocation`:

- `.inline` — docked in `YouTubeWatchView` (the watch page); playback is
  controlled from the player bar (at the bottom, or on the video — see
  [Controls on Video](#controls-on-video))
- `.floating` — hosted by `YouTubeVideoWindowController`
- `.playerBar` — shrunk into the YouTube player bar's leading slot
  (`YouTubePlayerBarSurfaceSlot`, ADR-0073)
- `.none` — no playback

Handoff rules:

- Opening a watch view auto-plays (or adopts the surface if its video is
  already playing, from the floating window or the player bar).
- Navigating away within YouTube while **playing** hands the surface off as
  `youtubeLeaveVideoBehavior` says (Settings → YouTube → When You Leave a
  Playing Video): **Shrink into Player Bar** (the default) moves it into the
  player bar's slot, **Pop Out to a Window** opens the floating window, and
  **Stop** stops playback. While **paused**, playback stops whatever the
  choice. The earlier `popOutVideoOnNavigateAway` toggle carries over: on
  becomes Pop Out, off becomes Stop. The setting gates only this automatic
  hand-off — the player-bar PiP / Full-view buttons and the `specto://` URL
  scheme open the floating window regardless.
- In the player bar the video keeps playing while the user browses. The slot
  is the bar's first element, outside its customizable items; with Shrink
  chosen it shows the current video's thumbnail when the video isn't in it,
  and the Thumbnail item steps aside. A click on the slot (or **Return to
  Video** on hover) opens the watch page, which adopts the surface without a
  reload; hover also offers **Pop Out to a Window** and **Close Video**. Every
  YouTube page carries its own bar, so `YouTubePlayerBarSurfaceSlots` lets
  only the newest slot in the window claim the surface during navigation.
  Full view from the bar uses the floating window's full screen and returns
  to the watch page when it ends.
- **Toggling to Music pauses the docked video in place** — no pop-out
  appears, and toggling back restores the same watch view (the YouTube
  drill-in path lives in `YouTubeViewModelStore`, which survives source
  switches). A video in the player bar pauses there too. A deliberately
  popped-out window keeps playing.
- Closing the main window with the red button hides it and keeps an inline
  video playing as background audio. This never opens the floating window,
  even when automatic pop-out is enabled. Reopening Specto restores the same
  live inline surface.
- Closing the floating window stops playback.

The pop-out window is aspect-locked to 16:9 (512×288 minimum), shows the
full player bar and traffic lights as hover chrome over corner-to-corner
video, and its green button enters fullscreen. Fullscreen entered from
the inline watch view docks the video back inline when fullscreen exits.

SpectoApp observes `surfaceLocation` and opens/closes the floating window;
`NSView` reparenting (`ensureInHierarchy`) moves the WebView between
containers without interrupting playback.

### Float on Top

When enabled, the regular YouTube pop-out stays above standard windows on its
current Space. **Float on Top** is off by default and persists across pop-out
closure and app relaunch. It can be changed from any of these synchronized
controls:

- Settings → YouTube → Video Window → Float on Top.
- View → Float on Top while the pop-out is active.
- The pin control in the detached player bar.

Float on Top affects only the normal windowed pop-out. Fullscreen and pop-in
behavior remain unchanged from the user's perspective. Visibility is not
guaranteed across different Spaces or Stage Manager sets, above higher-level
windows, or over another application's fullscreen Space. The setting applies
only to the regular YouTube pop-out; YouTube Music's separate video window is
unchanged.

### Shorts

The Shorts surface is a vertical snap-paging player: opening it
autoplays the first short (9:16 surface docked in the page), trackpad
scrolling pages between shorts, and each page autoplays as it settles.
A transparent overlay forwards scroll events past the WKWebView (which
would otherwise swallow them). Shorts are detected in feeds (reel
endpoints, `/shorts/` URLs, portrait lockups, shorts shelves), stripped
from the regular grids, and routed to this surface.

### Watch Page

Below the video, the layout is two-column: title/metadata/channel and
chapters/comments down the left, the related rail down the right.
Chapters come from the watch page's `next` response (see Endpoints above), show
as a horizontal scroller with chevron paging controls that hugs the cards, and
seek the active video natively. The Chapters header collapses the shelf.
Comments come from the watch page's `comment-item-section` continuation
(entity-payload mutations joined to comment view models, with a legacy
`commentRenderer` fallback): paged reading, posting via
`comment/create_comment`, like/dislike toggles via
`comment/perform_comment_action` (like/unlike/dislike/undislike action
tokens), expandable reply threads, and author → channel navigation.

When enabled by a validated request profile and an eligible watch response, Ask
Gemini appears as a sparkles action in the top toolbar. Activating it presents a
top-centered floating glass panel while leaving Related in place. The panel
discloses that YouTube generates the responses, prepares lazily, shows a
height-bounded selectable transcript, disables all interactions during a
single in-flight request, and offers New Chat after the first turn or when a
submission outcome is uncertain. The input row matches the Music command bar
and is enabled only for the validated first free-text turn. Outside click,
Escape, or the close control dismisses the
panel without discarding its current watch-scoped conversation. The
conversation is owned by the current watch view—not `YouTubeViewModelStore`—and
is discarded on navigation, source/account/authentication changes, cancellation,
or app termination.

### Ads

Specto does not block ads. During an ad, `STATE_UPDATE.isAd` is true and
the native scrubber is disabled; YouTube Premium accounts see no ads.

## Testing

- Parser tests run against sanitized captured fixtures in
  `Tests/SpectoTests/Fixtures/YouTube/` (captured via
  `api-explorer --youtube … -o`). Re-capture when YouTube ships renderer
  changes.
- `MockYouTubeClient` (unit tests) and `MockUITestYouTubeClient`
  (UI-test mode) stub `YouTubeClientProtocol`.
- `YouTubePlayerService` takes an injectable `YouTubeWatchPlaybackControlling`
  so playback state tests never create WebViews.
- `InnerTubeSupportTests` pins SAPISIDHASH vectors for both origins —
  if those fail, auth is broken app-wide.
- `YouTubeAskCoreTests` use small placeholder-only fixtures to cover bounded wire
  formats, strict YouChat parsing, decoy rejection, server order, sanitization,
  and accidental-secret detection. `YouTubeAskTransportTests`,
  `YouTubeAskClientTests`, and `YouTubeAskViewModelTests` cover redirect and
  response bounds, exact request shapes, identity fencing, direct-versus-
  materialized free-text capability provenance, single-flight behavior, New
  Chat, and command consumption without contacting YouTube.
- Ask UI tests are never part of routine verification because they launch the
  app. Run them only after explicit human approval. The read-only
  `ask-video-parity` command is a manual compatibility check, not a unit test and
  not evidence of a passing profile unless signed-in eligibility is confirmed.

## Known Limitations / Future Work

- Ask Gemini production uses the fixed WEB request profile selected explicitly
  by the app. Eligibility remains dependent on YouTube returning a supported
  YouChat bootstrap for the signed-in primary account and current video. See
  [ADR-0032](adr/0032-youtube-ask-gemini.md) and the
  [API discovery record](api-discovery.md#youtube-ask-gemini--youchat-investigation-2026-07-27).
- Ask Gemini supports repeated free-text turns with the validated `get_panel`
  shape and one consumed action per bound conversation revision. It does not
  invent additional multi-turn fields, and still omits `streaming_panel`, brand
  accounts, persisted conversations, telemetry, clickable generated links, and
  Apple Intelligence dependencies.
- YouTube's own autonav stays disabled. With Autoplay on (the switch over
  Related, or Settings → YouTube), a video that plays to its end shows an
  "Up Next" card over the video and plays the first related video after five
  seconds; the card can play it now or cancel. Off by default, a finished
  video shows its ended state and the bar's next button advances manually.
- Initial like state is not parsed (actions are optimistic from
  `.none`); subscribe state is seeded from watch-next.
- Watch-page DOM selectors (`#movie_player`, autonav toggle) can shift;
  the extraction enforcement loop and `api-explorer --youtube` are the
  debugging tools of choice.
- Reply posting and comment sorting controls are intentionally minimal; the
  current watch page supports loading top-level comments, posting a top-level
  comment, and optimistic like/dislike toggles.

Chapter markers are available from the same `next` watch-page response for
videos that expose chapters. The stable watch-page path observed on
2026-07-07 is `playerOverlays…multiMarkersPlayerBarRenderer.markersMap[].value.chapters[]`
with `chapterRenderer.timeRangeStartMillis`, `title.simpleText`, and
thumbnails. The response can also contain `macroMarkersListItemRenderer` entries
in the chapters panel or structured description; those are useful fallbacks but
can be duplicated. Heatmap `macroMarkersListEntity.markersList` data is separate
and should not be treated as chapters.
