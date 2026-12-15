# ADR-0079: Home on iPhone and iPad is laid out by its user

## Status

Accepted on 2026-12-10. Built for a real iPhone and installed there; the screens have not been
seen by me, in a simulator or on the device. The number follows the Mac repository's ADRs (which
reach 0072) so the two sets cannot collide.

[ADR-0081](0081-one-home-and-the-edge-to-edge-video.md) changes the default order, where the buttons
sit, what a picked category replaces and how the picked button looks, and brings this Home to the
Mac.

## Context

Home on the phone drew what the shared `YouTubeHomeViewModel` publishes in the Mac's order:
Continue Watching, the feed's own shelves, a rail for each of the first two personalized topics,
and only then the recommendations. On a phone that is three or four screens of rails before the
feed. The app's user asked to decide what Home shows and in which order, proposed the categories
as a row of buttons named after them instead of rows of videos, and asked that videos only a
channel's paying members can watch stay out of their feeds.

## Decision

- **Home is three parts**: Continue Watching, Categories and Recommendations (`HomePart`).
  Settings ▸ YouTube ▸ Home orders them by dragging and turns each on or off. The last part left
  on cannot be turned off, so Home is never empty by choice.
- **Categories are buttons by default.** A row of glass buttons, All first, named after the
  feed's own shelves and its topics. A button fills the page with that category's videos, as a
  chip does on YouTube's own Home, until All is picked again. The other choice is the rows of
  videos Home had before. The default order is the buttons, Continue Watching, the feed.
  The buttons choose what stands in the feed's place, so they need a feed: with Recommendations
  turned off, or with none (a guest's Home is rails only), the categories are rows again.
- **The view model says which topics the feed offered** (`topicChips`): all of them up to its
  rail cap, loaded or not. A topic whose rail the model has loaded shows that rail's videos; any
  other is asked for by name through `getHomeTopicFeed`, which the model already used
  (`HomeTopics`). The Mac's Home is unchanged.
- **Feeds leave members-only videos out** while Hide Members-Only Videos is on, which it is by
  default (`[YouTubeVideo].forFeed`): Home's categories and feed, Subscriptions, Explore, search
  results and Up Next, and so also what plays next by itself. Continue Watching, channel pages,
  playlists and History show everything: they are the account's own or a channel's own.

## Consequences

- The model still loads the first two topics' rails at launch though the buttons may never show
  them. Those two requests were made before as well, and a tap on either button then needs none.
- **The app cannot tell which channels the account is a paying member of.** YouTube marks a
  members-only video the same for a member and for anyone else, and the page that lists an
  account's memberships could not be read here: the API explorer found no signed-in session on
  this Mac, so no response shape is known and no parser was written from a guess. A member of a
  channel turns the setting off to see that channel's members-only videos in feeds. Reading the
  memberships page, once a session is at hand, would let the filter spare those channels.
- Feedback ("Not interested") is offered on Home's rails and feed, not in a picked category's
  grid: the model removes a dismissed card from what it holds, and a topic loaded for a button
  is held by `HomeTopics`.
- A page of the feed that held only members-only videos would add no card, and with no new card
  the next page is not asked for. Not seen; a feed that is mostly members-only would show it.
