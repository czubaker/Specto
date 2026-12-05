# ADR-0071: The Guest's own feeds

## Status

Accepted.

## Context

The Guest keeps a library on this Mac (ADR-0069): likes, subscribed channels,
watch history with positions. The screens built on an account's
recommendations still came from YouTube without cookies, and signed out
YouTube's Home holds nothing but a nudge to search (`feedNudgeRenderer`, no
videos). The YouTube Subscriptions page listed the Guest's channels with no
videos, and the toolbar's notification inbox showed only for an account.

The Guest goes to YouTube without cookies and plays in a non-persistent store
(ADR-0069, plan decision 3), so nothing YouTube personalizes can fill these
pages. They have to be built on this Mac from what the Guest keeps.

## Decision

- **New from subscriptions.** Each subscribed channel's public feed,
  `https://www.youtube.com/feeds/videos.xml?channel_id=<id>`, lists its 15
  latest uploads with the exact time each went up and marks Shorts by a
  `/shorts/` link. `GuestSubscriptionFeed` fetches it for every channel the
  Guest subscribes to, four at a time, keeps each channel's uploads for 30
  minutes, and merges them newest first (up to 150 videos). A request for a
  channel already being fetched shares that fetch. A channel whose feed
  fails keeps what it showed last and is tried again after five minutes;
  when no channel has loaded and one failed, the page shows the error. An ID
  that isn't a channel's (`UC` and 22 characters) has no feed and is skipped.
  - The feeds go out from their own session with cookies off, so a request
    carries nothing about the Guest or an account signed in elsewhere, and a
    response can't set any.
  - The channel's Videos tab (`browse` with the tab's params) was the other
    candidate. It has durations, but its dates are relative ("3 days ago") in
    the app's language, which can't order uploads across channels or tell
    which ones are new. It costs one request per channel too.
  - `YouTubeClient.getSubscriptionsFeed()` answers with it for the Guest, so
    the Subscriptions page shows the videos above its channels. Shorts are
    kept apart, as an account's feed has them. Dates are written on this Mac
    in the app's language. The feed has no durations, so none are shown; it
    has view counts, which aren't used.
- **YouTube Home for the Guest** starts with its own rails: Continue Watching
  from its history (ADR-0069), then New from Subscriptions, the 20 newest
  videos without Shorts. YouTube's public rails (the Explore destinations),
  which Home showed only when it had nothing else, now follow them. The
  subscriptions rail loads on its own, so a Guest with many channels doesn't
  hold up the rest of Home, and takes its place after Continue Watching
  when it lands. A Google account's Home is unchanged.
- **Mixes from likes.** YouTube Music's Home gets a "Mixes from Your Likes"
  shelf at the top for the Guest: up to ten liked songs, one per artist,
  newest liked first. With more artists than that, the window moves on by
  ten each day, so the shelf changes from day to day but not while you look
  at it. A song card on Home already starts that song's radio, which is the
  mix. YouTube Music's radio and mixes for the Guest leave out the songs it
  disliked, keeping the song a radio starts from, so a thumbs down keeps a
  song out of its mixes. A mix page that this leaves empty is skipped for
  the next one, three pages at most, so the mix doesn't stop there.
- **Notifications.** The toolbar's inbox shows for the Guest too, with the
  uploads from its channels in the last seven days, newest first (up to 30),
  from the same feed. The badge counts the ones not yet seen, as for an account, and
  the inbox's poll refetches only channels whose 30 minutes are up. There are
  no system banners: they would need a permission prompt and a setting for
  something the inbox already shows.
- **Tour.** The inbox has a step that shows only to the Guest, the first time
  it appears (revision 1.5.0).

## Consequences

- A Guest subscribed to many channels sends that many small requests every 30
  minutes while the app runs (a feed is about 18 KB), never more than four at
  once.
- The feed URL isn't part of InnerTube. If YouTube stops serving it, the
  Guest's feeds go empty while everything else keeps working; the channel's
  Videos tab is the fallback to build then.
- Only the 15 latest uploads of each channel are known, so a channel that
  posts many Shorts a day can push its longer videos out of the feed.
- YouTube sees which channels' feeds this Mac asks for, as it sees the
  channel pages the Guest opens. Without cookies nothing ties those requests
  to an account. The Guest's likes and dislikes stay on this Mac: a card on
  the mixes shelf sends YouTube Music only the song it starts, as any song's
  radio does, and disliked songs are taken out of a radio after it arrives.
