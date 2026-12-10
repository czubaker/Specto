# Native AVPlayer prototype for Specto (`yt-native-proto`)

2026-12-10/11, branch `proto/native-player` on czubaker/Specto (on main 8383b61d; not for merging, no PR).

## Verdict

**Drop.** Signed out, without forging YouTube's attestation, no route gives a full stream for
ordinary videos, live streams or songs:

- **VOD:** of 22 varied public videos, the best route (`IOS`) plays **1** fully through HLS
  (`dQw4w9WgXcQ`, a special case), plus 2 that are shorter than a minute. Every other plain file
  stops serving about one minute into the media.
- **Live:** `ANDROID_VR` lists an HLS manifest for 7 of 7 live streams, but its segments stop
  serving after **40–45 s of media** (HTTP 403 for every later segment). In the app, AVPlayer's
  live stream failed at 43 s and the prototype handed it to the web player. (My first coverage
  pass called live "full" because it fetched one segment at the live edge; following the stream
  with `stream-live-soak` corrected it.)
- **YouTube Music (audio only):** songs (Art Tracks, music videos) have no manifest on any client,
  and their sound-only files stop about 70 s in.

**What it would save, where it works** (the one full VOD, same 720p as the web player): the
whole app uses **239 MB instead of 860–900 MB** while a video plays, because the 570–680 MB
`WebContent` process disappears. Instructions are the same (17.7 G vs 17.3–18.3 G per minute),
energy is about the same (35 mW vs 37–44 mW), and so are the start (playing at 1.2–2.2 s vs 1.5–1.9 s)
and memory after closing (185–191 MB vs 194–221 MB). The saving is memory, not CPU, and it isn't
reachable for real videos.

## 1. What the page itself plays (inside a WKWebView like Specto's)

`api-explorer page-streams <id>` loads the watch page offscreen, muted, signed out, with Specto's
Safari user agent and `SOCS=CAI`, and hooks the page before its scripts run.

- Client: `WEB` `2.20261208.11.00` (`ytcfg` `INNERTUBE_CLIENT_NAME`/`VERSION`). No Safari-specific
  client.
- `<video>` is fed through **Media Source** (`blob:`; the object is a `MediaSource`, not
  `ManagedMediaSource`), never a native HLS `src`.
- Content arrives over **SABR**: `POST …googlevideo.com/videoplayback?…&sabr=1` with a protobuf
  body. Ads come over plain `GET /videoplayback` (progressive, `ratebypass`).
- The page's player response has `adaptiveFormats` **without any URL** (SABR only) and
  `serverAbrStreamingUrl`. `hlsManifestUrl` appears only for `dQw4w9WgXcQ` (1 of 22).
- No request carries the attestation token (`pot`) in its URL. It travels inside the SABR body
  (`StreamerContext.po_token`, field 19 → 2 per LuanRT/googlevideo's protos). In the offscreen
  probe it stayed a 10-byte placeholder (the page sat in a pre-roll ad; the probe has no ad
  blocker).

**Hybrid route ("the page authorizes, AVPlayer plays"): doesn't exist.**
- There is no manifest URL to take for 21 of 22 videos.
- Where there is one (`dQw4w9WgXcQ`), its segments are refused outside the page: the first and the
  last are both HTTP 403.
- The page's token, appended as `pot` to the `IOS`/`ANDROID_VR` file URLs (with the page's own
  visitor data in the request), changed nothing: still 403 past the first minute. That's
  expected, since those clients' tokens come from app attestation, not BotGuard.
- The only way to reuse the page's authorization would be to speak SABR natively (see §4).

## 2. InnerTube clients and coverage

All signed out, `SOCS=CAI`, visitor ID from `youtubei/v1/visitor_id` or the home page.
`api-explorer stream-coverage` (verdict = a request at 90% of the stream succeeds; for live, the newest segment, which `stream-live-soak` later showed isn't enough).

| Route | Answer | Plays fully |
|---|---|---|
| `IOS` 20.10.4 | `OK`; HLS only for `dQw4w9WgXcQ`; plain files otherwise | 3/22 VOD (1 via HLS, 2 because < 1 min); 0/7 live |
| `ANDROID_VR` 1.65.10 | `OK`; HLS for live streams (and briefly a just-ended one); plain files otherwise | 3/22 VOD (1 post-live HLS that vanished within the hour, 2 < 1 min); **0/7 live**: HLS listed, segments 403 after 40–45 s of media |
| `WEB` + Safari UA ("web_safari") | without `signatureTimestamp`: `UNPLAYABLE` "The page needs to be reloaded."; with it: `OK`, SABR only, no URLs; HLS only for `dQw4w9WgXcQ`, 403 | 0 |
| `WEB` + Chrome UA | same, never HLS | 0 |
| `MWEB` | as `WEB` + one 360p muxed file, 403 deep | 0 |
| `TVHTML5` 7.x | `UNPLAYABLE` "The page needs to be reloaded." with or without the timestamp | 0 |
| `WEB_EMBEDDED_PLAYER` | `ERROR` "This video is unavailable" | 0 |
| `TVHTML5_SIMPLY_EMBEDDED_PLAYER` | `ERROR` "YouTube is no longer supported in this application or device." | 0 |
| `GET /watch` HTML (`ytInitialPlayerResponse`) | SABR; HLS only for `dQw4w9WgXcQ`, 403 | 0 |
| `GET /embed` HTML | no player response | 0 |

Per video (22 VOD + 7 live):

| Kind | Video | IOS | ANDROID_VR | Watch page (Safari UA) |
|---|---|---|---|---|
| music video (old, special) | dQw4w9WgXcQ | **HLS full** (2160p) | first minute | HLS listed, segments 403 |
| oldest upload, 19 s | jNQXAC9IVRw | files full (< 1 min) | files full (< 1 min) | SABR only |
| ordinary | aircAruvnKk | first minute | first minute | SABR only |
| ordinary | HeQX2HjkcNo | first minute | first minute | SABR only |
| dubbed (multi-audio) | 0e3GPea1Tyg | first minute | first minute | SABR only |
| dubbed, new | 6C-xmYnZ_Rc | first minute | first minute | SABR only |
| music video (VEVO) | kJQP7kiw5Fk | first minute | first minute | SABR only |
| music video | fJ9rUzIMcZQ | first minute | first minute | SABR only |
| song (Art Track) | BSTsnWoslP4 | first minute | first minute | SABR only |
| song (Art Track) | J7p4bzqLvCw | first minute | first minute | SABR only |
| ended live (recording removed) | jfKfPfyJRdk | UNPLAYABLE | UNPLAYABLE | UNPLAYABLE |
| live news | 8Stmqwc3viI | first minute | HLS listed (1080p); soak inconclusive (stream stalled) | SABR only |
| fresh upload (1 h) | TXttxRCsOvA | first minute | first minute | SABR only |
| fresh, just-ended live | EA_UjdVjn6g | first minute | HLS full, gone an hour later | SABR only |
| Short (> 1 min) | 2RUzxBr8GaA | first minute | first minute | SABR only |
| Short (< 1 min) | 34zsuyQn_W0 | files full (< 1 min) | files full (< 1 min) | SABR only |
| age-restricted | Tq92D6wQ1mg | LOGIN_REQUIRED | LOGIN_REQUIRED | LOGIN_REQUIRED |
| age-restricted | HtVdAasjOgU | LOGIN_REQUIRED | LOGIN_REQUIRED | LOGIN_REQUIRED |
| 4K | LXb3EKWsInQ | first minute | first minute | SABR only |
| 3-hour podcast | 69lmLakvDdE | first minute | first minute | SABR only |
| made for kids | XqZsoesa55w | first minute | UNPLAYABLE | SABR only |
| trailer | TcMBFSGVi1c | first minute | first minute | SABR only |
| live radio ×6 | t3fvgmDDmdc, 7e7oWCy-U8U, 36YnV9STBqc, b-bK2Vn3D38, Dx5qFachd3A, x-JC7sJJUW8 | first minute | HLS listed (720–1080p) ×6; **stops after 40–45 s** (36YnV9STBqc, t3fvgmDDmdc soaked) | not probed |

"first minute": `OK` with plain files, which serve only the first ~61–70 s of media (no
manifest). "files full": the whole file is under a minute. "SABR only": formats without URLs.
Raw output stayed in the session's scratchpad; `stream-coverage` regenerates it.

**The one-minute cut.** `api-explorer stream-cutoff` bisects where plain files stop serving. Every
format stops at **61–70 s of media**, whatever its size: 765 kB into a 3.9 MB file, 4.9 MB into a
1 GB one, identical on `IOS` and `ANDROID_VR`. (The iOS port's "about 10 MB" was this, at that
video's bitrate.) YouTube serves everyone the first minute so its player can start before the
token is ready. Files shorter than that serve whole, so short Shorts could play natively (through
an `AVMutableComposition` of the video-only and audio-only files; not built).

**The live cut.** `api-explorer stream-live-soak <id>` follows a live stream like a player: it
joins three segments from the live edge, refreshes the playlist every target duration and
downloads each new segment.

| Stream | Segments | Served | First 403 |
|---|---|---|---|
| 36YnV9STBqc (radio), 150 s | 5 s, 720p | 40 s of media | 33 s after joining; every later segment 403 |
| t3fvgmDDmdc (radio), 75 s | 5 s, 720p | 45 s of media | 34 s after joining |
| 8Stmqwc3viI (news), 75 s | 2 s, 720p | 6 s | none, but the playlist stopped growing (inconclusive) |

The same limit as the files, counted in media served: YouTube lets every client start before the
token is ready, then wants it. The prototype's live run in the app shows it too: AVPlayer failed
at 43 s and the web player took over. Asking for a fresh manifest every half minute to get past
the limit would be circumventing it; not tried.

Stability: re-probed three times over 20 minutes, the `IOS` manifest for `dQw4w9WgXcQ` held, and
AVPlayer played it fully (including a seek to the middle) in every run tonight. The post-live
manifest (`EA_UjdVjn6g`) was gone an hour later.

## 3. The prototype

Behind `SPECTO_PLAYER=native` (an environment variable read only by debug builds; unset, or in a
release build, Specto is unchanged; the trace hooks are debug-only too):

- `NativeYouTubeStreamResolver`: `IOS`, then `ANDROID_VR` with a visitor ID; returns the HLS
  manifest or nil.
- `NativeYouTubePlayback`: conforms to Specto's existing `YouTubeWatchPlaybackControlling`, so
  `YouTubePlayerService` and the YouTube player bar drive it unchanged (play/pause, seek, volume,
  rate, captions via HLS subtitle renditions, end → autoplay/queue). The video is an
  `AVPlayerLayer` view in the same container the web view uses (inline and floating window).
  No manifest, or a stream failure mid-play → the web player loads the video (at the current
  position).
  A seek or pause that arrives during the 0.5–0.8 s of resolving is kept and applied when the
  stream starts.
- `SPECTO_PLAYER=webwrap`: same wrapper, always web (a baseline); `SPECTO_PROTO_*` vars drive a
  scripted, traced run (open a link, seek to the middle, stop).

**The web fallback doesn't work in the prototype.** For a video without a manifest the resolver
gives up after 0.6 s and loads the watch page; the page loads (in the window, `<video>` ready),
plays 0.8 s, pauses, and no page update reaches `YouTubePlayerService` (its position stays 0). The
same happens after the live stream fails. The wrapper loads the page behind the service's back,
and the service's update admission (document generation, playback occurrence) doesn't take it; a
real version would ask the service to reload the video. Not fixed: the route is dropped anyway.

Not done in the prototype: quality menu (AVPlayer picks the variant), audio-track menu, system
PiP and an AirPlay route picker (both possible with AVKit), SponsorBlock (a web extension today),
watch history (signed out, so nothing reaches the account).

## 4. Forged-attestation routes: how open-source clients do it (not built)

Every broad route left needs YouTube's attestation (PO token) and, for the web clients, either the
player's signature/`n` transforms or SABR:

- **yt-dlp**: PO-token provider plugins (e.g. bgutil) run BotGuard in a headless browser or a
  jsdom/Deno sandbox; since late 2025 an external JS runtime (Deno) is required to run the
  player's signature/`n` code ("EJS"). Uses `web_safari` HLS, `mweb`, `tv` with tokens.
- **NewPipe**: mints tokens by running BotGuard in an Android WebView; Rhino runs the `n`/signature
  code.
- **FreeTube / YouTube.js (LuanRT)**: BotGuard in a hidden window (bgutils), media over SABR with
  the `googlevideo` library (UMP framing + protobuf), into MSE.
- **Invidious**: a companion that runs the player JS (inv_sig_helper) plus a token generator.

On macOS all of it is technically possible (WKWebView/JavaScriptCore can run BotGuard and the
player JS), but AVPlayer can't take SABR either: it would need a SABR client plus a local HLS/fMP4
repackager (or `AVSampleBufferDisplayLayer` rendering). These projects break every few weeks and
their maintainers ship fixes continually. Cost: weeks to build, permanent maintenance, and it is
exactly the attestation circumvention this task excludes. **Feasibility verdict: possible, not
worth it, and out of bounds.**

## 5. Measurements

`docs/prototypes/native-player/` on the branch: `run-series.sh` runs each configuration in a fresh
launch of the prototype build (own bundle ID and container, Guest, no ad blocker installed,
muted); `measure.py` samples the app plus every process it is responsible for (WebKit
WebContent/GPU/Networking, VTDecoderXPCService, audio helper) through `proc_pid_rusage` v6 and
`ioreg` GPU time; `summarize.py` prints these tables. Window: 60 s of steady playback starting 5 s
after playback starts; seek to the middle at 70 s, stop at 100 s. Same video for both players
(`dQw4w9WgXcQ`, the one with a full native stream). Load average was 3–10 from other sessions'
builds: trust footprint and instructions; CPU %, energy and timings move with load.

| Run | Footprint mean (max), MB | Instructions, G / 60 s | Energy, mW | CPU, % of a core | GPU, % | Playing, ms | Seek, ms |
|---|---|---|---|---|---|---|---|
| Idle app, no video (30 s) | 166.7 (169.4) | 10.5 | 23.8 | 14.3 | 3.8 | – | – |
| VOD native #1, 1080p | 284.3 (287.9) | 17.2 | 36.4 | 21.6 | 2.7 | 2167 | 575 |
| VOD native #2, 1080p | 276.6 (290.9) | 17.6 | 40.9 | 18.8 | 0.9 | 1213 | 536 |
| **VOD native, capped to 720p** | **239.4** (246.2) | 17.7 | 34.9 | 24.2 | 3.7 | 1890 | 482 |
| **VOD web #1, 720p** | **874.2** (915.5) | 17.3 | 43.9 | 18.1 | 2.6 | 1460 | page 202, then paused |
| VOD web #2, 720p | 898.9 (926.4) | 17.4 | 37.1 | 14.9 | 0.5 | 1509 | page 251, then paused |
| VOD web #3, 720p | 860.4 (903.0) | 18.3 | 38.3 | 20.4 | 3.4 | 1904 | page 117, then paused |
| Live web (36YnV9STBqc) | 1027.6 (1074.9) | 20.2 | 49.2 | 20.2 | 1.9 | 2316 | – |
| Live native | invalid: the stream failed at 43 s and the web player loaded inside the window | | | | | 3168 | – |
| Song, bare AVPlayer, audio only (HLS AAC) | 173.8 (178.9) | 11.1 | 28.2 | 14.3 | 3.5 | 1317 | – |
| Song, YouTube Music web view | invalid: didn't play in this guest debug build (WebContent 46 MB, instructions at idle) | | | | | | |

| Run | Before the link, MB | After stop, MB | Biggest processes while playing, MB |
|---|---|---|---|
| VOD native, 720p | 149.9 | 185.3 | Specto 205.1, VTDecoderXPCService 23.4, WebKit.Networking 5.9, audio helper 2.9 |
| VOD native, 1080p (#1, #2) | 157–164 | 189–191 | Specto 229–232, VTDecoderXPCService 47.6, WebKit.Networking 5.6 |
| VOD web, 720p (#1–#3) | 153–158 | 194–221 | WebContent 572–677, Specto 164–178, WebKit.GPU 24–26, VTDecoderXPCService 22–24 |
| Live web | 152.3 | 216.5 | WebContent 785, Specto 171, WebKit.GPU 26, VTDecoderXPCService 19 |
| Song, bare AVPlayer | 153.8 | 174.4 | Specto 167.9, WebKit.Networking 5.6, audio helper 2.8 |

Reading it:

- **Footprint:** at the same 720p, the native player adds 73 MB to the idle app and the web player
  ~700 MB, nearly all in `WebContent` (YouTube's page and its MSE buffers). 1080p native costs
  another ~40 MB (the decoder service doubles).
- **Instructions:** the same for both players, ~7 G per minute over the idle app's 10.5 G. Most of
  the web player's CPU work is decoding and compositing, which AVPlayer does too; YouTube's page
  JS isn't where the time goes.
- **Energy and CPU:** within the noise of a loaded machine (35–41 mW native, 37–44 mW web).
- **Start:** the same range. "Playing" is AVPlayer's time control status turning to playing
  (its layer shows the first frame 0.05–0.18 s earlier), and for the web player the page
  reporting playing with progress past 0.05 s, polled every 20 ms (so it reads up to ~70 ms
  late). Native pays one InnerTube request (0.5–0.8 s) before AVPlayer starts; the web player is
  quick here because Specto keeps its WebKit process warm.
- **Seek:** native lands and plays again in 0.48–0.58 s. The web player's page finishes the seek in
  0.12–0.25 s and then stays paused (side finding below), so it has no comparable number.
- **After closing:** native returns to 185–191 MB, web to 194–221 MB (WebKit's GPU and Networking
  processes stay).
- **Audio only:** a bare AVPlayer on the song's HLS AAC rendition adds 7 MB and 0.6 G
  instructions/min over idle. There's no web baseline from this build; the `yt-player-perf`
  session's music numbers are the reference.
- **Fallback cost:** a video without a manifest spends 0.6 s in the resolver before the web player
  starts (and in this prototype the fallback then doesn't play; §3). With the native path first,
  that 0.6 s would hit 95%+ of videos.

## 6. What changes for the user (native vs web)

| | Native (where it works) | Web player |
|---|---|---|
| Ads | none (the native clients' streams carry no ads; nothing is blocked) | uBlock add-on blocks them |
| Captions | HLS subtitle renditions (WebVTT), drawn by AVKit, also in PiP; `dQw4w9WgXcQ` has 5. Live: usually none | YouTube's, including auto-translate |
| Quality | AVPlayer's ABR; can be capped (`preferredMaximumResolution`), no exact pick; manifest lists up to 2160p (`IOS`), 720–1080p (live) | YouTube's menu |
| Audio tracks (dubs) | HLS lists them as renditions with `LANGUAGE`; not wired | YouTube's menu |
| Chapters | unchanged (Specto's own data, seeks through the service) | same |
| SponsorBlock | lost unless reimplemented natively (segments API + seeks) | add-on |
| Picture in Picture | Specto's floating window works; system PiP possible (AVKit) | floating window |
| AirPlay | native AVPlayer AirPlay (video), needs a route picker | page's AirPlay |
| Now Playing | Specto's own (`NowPlayingManager`) either way | same |
| Watch history | none (signed out) | recorded by the page when signed in |
| Age-restricted / members-only | not playable | playable signed in |
| Start | 1.2–2.2 s to playing (an InnerTube request, then HLS) | 1.5–1.9 s; +0.6 s for every video if the native path is tried first and fails |
| Seek | 0.48–0.58 s to playing at the new position | page seeks in 0.12–0.25 s, then stays paused in Specto today (side finding) |

## 7. Risks

- **Fragility.** The native clients are impersonations (`IOS` 20.10.4, `ANDROID_VR` 1.65.10). Over
  2024–2026 YouTube cut `IOS` from "HLS for most videos" (what yt-dlp relied on) to almost none,
  and capped every client's files at a minute. Live HLS on `ANDROID_VR` can go the same way any
  week; the fallback must always stay.
- **ToS.** Pretending to be YouTube's own apps and playing without ads breaks YouTube's terms more
  plainly than a page with an ad blocker. The requests are signed out, so no account is at risk,
  but rate limits or IP flags are possible.
- **Two players.** Every player feature then exists twice (web and native) with different gaps.

## 8. Recommendation

- **Drop the native engine**, for VOD, live and music. Without the attestation token there's no
  stream past the first 40–70 s; with a forged one it's a permanent arms race and out of bounds.
- **Don't ship the live fast path** the first pass suggested: live HLS is cut the same way.
- Keep the branch as a record. If YouTube ever serves signed-out HLS again, the prototype shows
  the shape: `NativeYouTubePlayback` conforms to `YouTubeWatchPlaybackControlling`, so the service
  and player bar drive it unchanged; the fallback must go through the service (§3).
- **The memory saving is the real lesson:** ~620 MB of every playing video is the watch page's
  `WebContent`. That's worth chasing on the web side (a lighter page, the `yt-embed-proto`
  session; trimming buffers), where it applies to every video.

## Side findings

- **Seeking in Specto main's web player leaves the video paused.** In 6 of 6 guest runs (debug
  build, Specto's own unwrapped path, launched by script and not touched by hand), `YouTubePlayerService.seek(to:)`
  → the page's `seekWithRecoveryScript` sets `video.currentTime`; the page finishes seeking within
  0.25 s and then stays paused (`getPlayerState() == 2`). An explicit `resume()` 1 s later makes
  the `<video>` play within 70 ms, yet 20 s later the service still reports paused at the seek
  target. The player bar's timeline, chapters and lyrics all seek through the same call. Not
  reproduced by hand (no UI tests tonight); worth a look by whoever owns the web player.
- Guest web playback in the debug container started tonight without the EU consent page, though
  main has no `SOCS=CAI` fix yet; not investigated.

## Files

- Branch `proto/native-player` (czubaker/Specto), commits on 8383b61d.
- `Sources/Specto/Services/Player/Native/` (resolver, controller, trace); hooks in
  `YouTubePlayerService.swift` and `YouTubeWatchSurfaceView.swift`.
- `Sources/APIExplorer/NativeStreamsProbe.swift`, `PageStreamsProbe.swift`: `streams`,
  `stream-coverage`, `stream-cutoff`, `page-streams`.
- `docs/api-discovery.md`: "Streams a native player could open".
- `docs/prototypes/native-player/`: this report, `run-series.sh`, `measure.py`, `summarize.py`.
- Raw results (per-run JSON with the trace, probe output) stayed in the session's scratchpad; rerun
  `run-series.sh` to regenerate them.
