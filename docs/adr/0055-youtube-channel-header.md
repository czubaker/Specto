# ADR-0055: A YouTube Channel Header Like youtube.com's

## Status

Accepted

## Context

- A channel page showed an 80 pt avatar, the name, the handle and subscriber count, and two lines of description. youtube.com also shows the banner, a verified mark, the video count, the first link, an About panel, Subscribe, and the notification bell for a channel the account follows. Users asked for Subscribe, the bell, and the rest of youtube.com's header.
- The channel `browse` response's header (`pageHeaderViewModel`) carries the banner, mark, metadata rows, description preview, first link and the About panel's continuation token (verified signed out with api-explorer, November 2026). Signed out, its Subscribe action is a sign-in modal and there is no bell. The signed-in header's subscribe button could not be captured for this change (the debug cookie export wasn't readable).
- Watch-next (`next`) already gives Kaset the account's subscription and the bell's options through `subscribeButtonRenderer`, verified signed in for the watch page's own Subscribe and bell.

## Decision

- **Header.** `ChannelPageParser.header(of:)` reads the banner (widest source), the mark (`CHECK_CIRCLE_FILLED` verified, `AUDIO_BADGE` official artist), every metadata part in YouTube's order and language (a channel that hides its subscriber count has no such part, so parts are joined, not picked by text), the description preview with its "...more", the first link with "and N more links", and the About token. Outside links skip YouTube's redirect page: the `q` destination opens directly, web addresses only.
- **Layout.** A banner at YouTube's ratio (about 6.2:1) with `CornerRadius.large`; under it a 120 pt avatar beside the name and mark, the metadata line, the description's first line with "more", the first link, and Subscribe with the bell. The description and "and N more links" open an About sheet that loads `aboutChannelViewModel` once: the whole description with links, every link, the channel URL and stats (subscribers, videos, views, joined, country).
- **Subscription and bell.** `YouTubeChannelViewModel.loadSubscription()` reads them from watch-next for one of the channel's own videos (the landing tab's, else the Videos or Shorts tab's first page), checking that the video's owner is the channel. The state goes into `YouTubeChannelSubscriptions`, so the watch page and the player bar show the same Subscribe. The page reads it again after every subscription change to the channel, wherever it was made, which brings the bell YouTube starts a new subscription at. Subscribe stays disabled until the state is known; Subscribed asks before unsubscribing. The bell is the watch page's `YouTubeNotificationBell` with YouTube's own options (All, Personalized, None).
- Signed out or in guest mode, the header has no Subscribe or bell, and nothing is read from watch-next.

## Consequences

- A channel page signed in costs one more read-only `next` request (two or three when the landing tab starts with other channels' videos), plus one after each subscription change.
- A channel with no videos or Shorts at all keeps Subscribe disabled.
- `swift run api-explorer --youtube channel-header <channelId>` prints what the header, the About panel and the watch-next subscription hold, so a signed-in run can confirm the shapes, and whether the signed-in header carries a subscribe button worth reading directly.
