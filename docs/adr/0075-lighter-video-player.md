# ADR-0075: The Lighter Video Player plays YouTube videos in the embed page, as an opt-in

## Status

Accepted.

## Context

Specto plays a YouTube video in a hidden web view holding YouTube's full watch page
(`www.youtube.com/watch?v=…`), and draws everything around the video itself: the player bar,
chapters, comments, chat. While a video plays the app takes 0.86–1.0 GB, and most of that is the
watch page's JavaScript application in WebKit's page process, not the video. Trimming what the
watch page lays out (#32) saved 85 MB on an ordinary video. A watch page with its images, fonts and
panels blocked saved 60 MB. Neither removes the application.

YouTube's embed page (`www.youtube.com/embed/<id>`) holds the same player (`#movie_player`, with the
same player API) without the rest of the site. A prototype (branch `proto/embed-player`, measured
on 2026-12-10, guest session, macOS 26) loaded it as the top-level document in the same web view:

- **Memory:** 486 MB for the whole app while playing, against 932 MB on the watch page (−48 %). The
  page process drops from about 630 to about 200 MB.
- **Start:** 0.48 s sooner to the first frame of content at the median (2.35 against 2.82 s),
  faster on 16 of 16 videos.
- **Features:** Specto's bridge works unchanged: state, quality, captions, audio tracks and dubs,
  rate, volume, ad detection, `ended` and autoplay, the player bar.
- **Coverage:** 17 of 20 test videos played as an embed. One (embedding turned off by its owner)
  played through a fallback to the watch page. Two played in neither mode for a guest.

Two findings shape how it can ship:

- **The embed needs Specto to name itself.** Loaded with no Referer, every video fails with
  "Error 153" (player configuration). A Referer of `https://www.youtube.com/` fails with "Error
  152-4". A Referer with an app origin, `https://com.czubaker.specto/`, plays.
- **Refusals are quiet.** A video that can't be embedded never reaches the player API and shows no
  error element. The reason is only in the page's inline config:
  `ytcfg.get('PLAYER_VARS').embedded_player_response` → `previewPlayabilityStatus`.

## Decision

- **An opt-in setting, off by default.** Settings → YouTube → **Lighter Video Player
  (Experimental)** (`SettingsManager.youtubeLighterPlayerEnabled`, key
  `settings.youtube.lighterPlayer`). Its note says it uses YouTube's embedded player, which needs
  less memory and starts faster, and that some videos fall back to the full YouTube page. It
  applies from the next video that loads; a playing video isn't reloaded.
- **The embed page, with the bare player.** `YouTubeEmbedPlayer.embedURL` asks for
  `autoplay=1&enablejsapi=1&playsinline=1&controls=0&rel=0&iv_load_policy=3&disablekb=1&fs=0`, a
  `start=` for a resume position, `v=<id>` (ignored by the player, but the shared ad detection
  reads the content video from it), and the document generation in the query and the fragment,
  as for the watch page. With `controls=0` and `rel=0` YouTube builds no control bar, related shelf
  or end screen, and `disablekb=1` keeps its in-page shortcuts from competing with Specto's.
- **Specto's Referer, and a direct load.** The embed request carries
  `Referer: https://com.czubaker.specto/`. It always goes through `WKWebView.load(_:)`: replacing
  the outgoing page in place (`location.replace`) would send that page's youtube.com URL as the
  Referer, which the embed player refuses.
- **Refusals fall back to the watch page, for the session.** A document-start script, a no-op
  outside `/embed/`, reads `previewPlayabilityStatus`, then the player's own playability status,
  then the error screen, and listens to the player's `onError`. Any status but OK posts
  `EMBED_ERROR` with the reason. Specto then:
  - marks the video as refused for the rest of the session (`YouTubeEmbedSession`), so a replay
    goes straight to the watch page;
  - loads the watch page in place of the embed, at the position the load meant to start from;
    after a player error mid-video (the embed already had media), where the content had got to.
  The message is taken from the document still loading as well as the committed one, because the
  embed can refuse before WebKit reports the navigation committed. Every other check on bridge
  messages stays: the video web view, its main frame, https on www.youtube.com, and a generation
  that is current or in flight.
- **A watchdog.** An embed that has no media to play 12 s after its load started, once its
  document has committed, falls back the same way. It covers a refusal the script misses (for
  example, if YouTube moves the config it reads) and an embed that never starts.
- **The generation gate accepts the embed page.** `WebPlaybackDocumentGeneration.isExpectedPlaybackURL`
  accepts `/embed/<id>` for the expected video, on www.youtube.com only, alongside `/watch?v=<id>`.
- **Not the default, and not the "lite" watch page.** The watch page stays the default player and
  the fallback. The prototype's watch page with heavy parts blocked isn't shipped: it saves too
  little.

## Why it's opt-in

- **Specto becomes visible to YouTube.** The embed only plays when the request names an app, so
  every embed play tells YouTube it comes from Specto. YouTube can count those plays, and can
  switch off embeds for Specto's Referer alone. If it does, every video still plays, through the
  refusal and the watch page, just later than without the setting.
- **YouTube's embed policy.** Embedded players fall under the YouTube API Services terms and the
  embedded-player policies, which expect the player's branding and controls to stay visible.
  Specto hides the page around the video, as it already does on the watch page, but on the embed
  path that conflicts with developer terms written for exactly this player, and Specto's Referer
  says who is doing it. Turning it on is the person's choice, and the setting says it's
  experimental.
- **Signed-in behaviour hasn't been checked.** The prototype ran only as a guest. Whether an embed
  play counts toward watch history and recommendations, whether Premium stays ad-free, how many
  ads a free account sees, and how members-only, private and age-restricted videos behave for a
  signed-in adult all need a real account. Members-only and private videos are expected to refuse
  and fall back, since the fallback covers any status but OK.
- **Refused videos pay twice.** A refusal costs a second page load, 0.4–2.1 s in the prototype's
  measurements, and the share of refused videos depends on what people watch.

## Consequences

- With the setting on, a playing video takes about half the memory and starts about half a second
  sooner, with the same player bar, quality, caption, audio-track and rate controls.
- A refused video plays on the watch page later than it would have without the setting, once per
  session. If YouTube moves the config the script reads, refusals wait for the 12 s watchdog: a
  black player for 12 s before the watch page.
- Specto's embed plays are identifiable as Specto's. If YouTube blocks them, the setting stops
  helping but nothing breaks.
- Before it becomes the default: a release as an opt-in, the signed-in checks above, and a measure
  on macOS 15.
- People updating see the account menu's tour step once, with a line about the setting (ADR-0067).
