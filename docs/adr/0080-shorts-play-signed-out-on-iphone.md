# ADR-0080: A signed-in viewer's shorts play without the account on iPhone and iPad

## Status

Accepted on 2026-12-11. Measured and seen on a real iPhone, signed in: the first short of the
feed starts and plays round. Swipes, taps and other shorts were not watched there.

## Context

The Shorts pager came to the phone on 2026-12-11. In the simulator, as a guest, it played. On
the phone, signed in, every short stood still under a play mark, and Play did nothing.

A trace and a probe on that phone (docs/mobile.md, "Why a signed-in viewer's shorts play without
the account") found:

- The app's own player has no stream for a short: YouTube's `IOS` client gives no HLS manifest
  for them. Shorts play in YouTube's web player.
- With the account's cookies YouTube answers every form of a short's watch address with
  `303 → http://www.youtube.com/shorts/<id>`. Without the sign-in cookies it answers `200` with
  the watch page.
- The web player's navigation rules admit the watch page of the expected video and nothing
  else, so the redirect was cancelled and the load reported as failed.

Ways to play the short:

1. **Follow YouTube to its Shorts page.** It is another page with another player
   (`#shorts-player`) inside a feed of its own. About thirty places in the page scripts and
   their styles are written for the watch page's `#movie_player`, they are shared with the Mac,
   and the only session that shows the Shorts page is a signed-in one on a real device.
2. **Change the video inside a watch page that is already loaded.** The phone does this from one
   short to the next, and it needs no navigation. It has no answer for the first short, which
   has no page to be changed in.
3. **Load the watch page without the account's cookies**, in the store a signed-out viewer's
   videos play in. YouTube gives the watch page there, and that path was the one already seen
   working in the simulator.

## Decision

The third. On iOS the navigation rules recognise the redirect to the expected video's Shorts page
(`WebPlaybackDocumentGeneration.isShortsPage`), refuse it as before and tell
`ShortsPageRedirect`, which starts the same video again in the cookie-free store once the
refused load has been reported. `ShortsFeedPlayback.playsSignedOut` then makes the feed start
its shorts there at once, until the account changes. The Mac's rules are untouched.

## Consequences

- Shorts play for a signed-in viewer, in the feed and wherever else a short is opened as a video.
- YouTube's page counts nothing the account watched in Shorts. The app reports it instead (see
  "The account's history" below). A short YouTube shows only to a signed-in viewer does not
  start.
- Likes, comments, Subscribe and Watch Later stay the account's: they go through the API.
- Going between a short and a song or a video that plays in the web player rebuilds the web view,
  since the two use different stores.
- The first short of a launch is loaded twice: once to meet the redirect, once without cookies.
  On the phone that took 0.2 s before the second load began.
- If YouTube starts redirecting a signed-out viewer too, shorts stand still again; the redirect
  is then left alone, as there is no third store to try.
- The Mac app goes through the same rules with the same cookies. Whether its Shorts stand still
  for a signed-in viewer was not looked at.
- Playing on the Shorts page itself, with the account, stays the first way above and is not
  built.

## The account's history (added 2026-12-12)

The decision above left a signed-in viewer's shorts out of the account's watch history, and
the user asked for them back. The app now tells YouTube itself what the page cannot.

The `player` answer for a signed-in account names two addresses on `s.youtube.com`
(`playbackTracking`). Measured on an iPhone on 2026-12-11: asking for the playback address with
the account's cookies answers `204` and the short is in the history four seconds later; the
watch-time address answers `204` as well.

- `YouTubeClient.beginWatchReport` and `finishWatchReport` ask for them; `YouTubeWatchReport`
  holds what one report needs and decides where the cookies may go (that host, those two paths,
  the video asked about).
- `SignedOutWatchReporter` in the iPhone app watches the player: a video in the web player's
  cookie-free store or in the app's own player, with an account signed in, is reported once it
  has played for a second, and how long it played is reported when it is left.
- A brand account reports nothing: the cookies name the primary account.
- The Mac app plays signed in and needs none of this; its client has the two calls and does not
  use them.
- The app's own player also plays without the account (`YouTubeStreamResolver` asks as the
  signed-out `IOS` client), so what it plays was missing from the history too. The user asked
  for it as well (2026-12-12), and it is reported the same way. The web player with the
  account's cookies is not: YouTube's page reports for itself there.
- The seconds reported are the ones the video really played, by the clock, not its position: a
  short goes round, a live stream's position is its place in the part that can be wound back,
  and a live stream's addresses say `len=0`.
- This is a request that changes the account's data, made without a tap. The user asked for it
  in those words; there is no setting for it. YouTube's own "pause watch history" still decides
  whether anything is kept.
