# ADR-0069: The Guest keeps a library on this Mac

## Status

Accepted. Supersedes the "browse without personalization" purpose of
[ADR-0024](0024-logged-in-guest-mode.md); its mechanics stay. Amended
2026-12-05: the Guest's own feeds arrived with
[ADR-0071](0071-guest-feeds.md).

## Context

Without a Google account, Specto was a browser for public content. Likes,
playlists, the Library, and History needed sign-in, and the account menu
offered a "Guest Mode" whose only point was to browse without
personalization. People who don't want to give an app their Google session
had no way to keep anything.

The plan for several Google accounts (up to five) and an account-free profile
settled that the separate guest mode goes away. The Guest becomes a profile
of its own: one click in the account menu, and what an account would keep on
YouTube's servers it keeps on this Mac. Only what Google does on an account's
behalf stays unavailable: posting comments, age-restricted videos, Premium,
sync with a phone.

## Decision

- **`GuestLibrary`** (`Services/Library/`) holds the Guest's likes and
  dislikes, own playlists, saved playlists and albums, followed artists and
  podcasts, and listening history. It stores the models the server responses
  already produce (`Song`, `Playlist`, `Album`, `Artist`, `PodcastShow`),
  without account-only fields such as feedback tokens. For YouTube it holds
  liked and disliked videos, Watch Later, own and saved playlists, subscribed
  channels, and watch history with where each video stopped. `YouTubeVideo`
  isn't `Codable` and carries fields that go stale (view counts, "1 year
  ago"), so those are stored as `GuestVideo` and friends
  (`GuestVideoModels.swift`), which keep what a row needs to draw.
- **Files** live in `Application Support/Specto/Profiles/guest/Library/`:
  `library.json`, and `history.json` (up to 10,000 plays and 10,000 watches).
  Version 2 of both files adds YouTube; a version 1 file loads as it is and
  is saved as version 2, so a Specto that knows only version 1 leaves it
  alone instead of rewriting it without the YouTube collections. As in
  `FavoritesManager`, writes are atomic and debounced. A file that exists but
  can't be read, or that has a version this Specto doesn't know, leaves its
  collection read-only instead of being replaced by an empty one; the client
  then refuses changes to it, so none shows up and vanishes at the next
  launch. Writes run off the main actor in the order they were scheduled.
- **The client is the seam.** While `AuthService.usesGuestLibrary` is true,
  `YTMusicClient` answers its account methods from `GuestLibrary`:
  `getLikedSongs`, `getLibraryContent`, `getPlaylist` for Liked Music and
  local playlists, `getHistory`, `rateSong`, `createPlaylist`,
  `addSongToPlaylist`, `subscribeToArtist`, and the rest. The screens, view
  models, optimistic library reconciliation, and `SongLikeStatusManager` don't
  change: they get the same models either way. Public methods still go to
  YouTube, without cookies, as for any signed-out request. `YouTubeClient`
  does the same: `getPlaylist` for liked videos (`LL`), Watch Later (`WL`) and
  local playlists, `getUserPlaylists`, `getHistory`, `getSubscribedChannels`,
  `rateVideo`, `setSubscribed`, `setPlaylistSaved`, Watch Later, and the Save
  menu. Watch pages and playlist pages it fetched get the Guest's
  subscription and saved state. `getSubscriptionsFeed` is empty until the
  Guest gets feeds of its own. *Amended 2026-12-05:* it now answers with
  the Guest's channels' uploads ([ADR-0071](0071-guest-feeds.md)).
- **Metadata.** Mutations carry only IDs. The places that start a mutation
  already have the model and pass it to `GuestLibrary` as a hint. Without a
  hint, the client asks the public endpoint (`next`, an artist, playlist, or
  podcast page). If that fails, the row is a placeholder. Reading Liked Music
  or a playlist that shows placeholders retries them in the background, up to
  25 at a time. YouTube's hints are the open video, the related videos, and
  the channel and playlist pages the client fetched.
- **Local playlist IDs** start with `specto-local:`, which no YouTube ID
  contains, so a local ID never reaches the server.
- **History** for a Google account is kept by YouTube when the player loads a
  track. `GuestHistoryRecorder` records the Guest's plays when a track is
  actually playing, once per track change. `GuestWatchRecorder` records a
  YouTube watch the same way and samples where the video is every 5 seconds
  while it plays. Positions stay in memory and are written on pause, when the
  video changes, and at quit, not every few seconds into a file that can hold
  thousands of entries. A video the Guest left partway resumes there, except
  within 30 seconds of either end, as YouTube does for an account. History
  for the Guest offers Remove from History and Clear History, since there is
  no myactivity.google.com to do it.
- **Two gates.** `hasLibrary` (a Google account or the Guest) gates likes,
  playlists, the Library, History, and favorites. `hasPersonalAccount` keeps
  gating what only Google provides: saving a song with server feedback
  tokens, comments, live chat, the notifications bell, brand accounts, and
  the AI command bar. *Amended 2026-12-05:* the bell shows for the Guest
  too, with new uploads from its channels ([ADR-0071](0071-guest-feeds.md)).
- **Scopes.** On sign-out the Guest takes the `guest` like-status and
  favorites scopes, so its likes never mix into the primary account's cache.
  Signing in leaves them.
- The account menu says **Guest**, "Library on this Mac", in place of
  "Guest Mode", "Browse without personalization".

## Consequences

- Without a Google account, Liked Music, Library, History, and own playlists
  work, and a like in the player bar, the Dock menu, or Shortcuts sticks. In
  YouTube, likes, Watch Later, subscriptions, saved playlists, and History
  with resume work.
- The Guest's library lives only on this Mac. Moving it to another Mac or into
  a Google account needs the export and transfer that come later. *Amended
  2026-12-05:* Move Library exports and imports it, reads Google Takeout,
  and copies between the Guest and a Google account
  ([ADR-0072](0072-moving-the-guest-library.md)).
- The Guest's requests still carry no cookies and its playback still uses a
  temporary WebKit store (ADR-0024). That makes it harder for YouTube to tie
  the Guest to a Google account or to an earlier launch, but doesn't rule it
  out: the network address and other signals can still link them.
- A playlist kept on this Mac has a `specto-local:` ID that `YTMusicClient`
  and `YouTubeClient` refuse to send to YouTube, including after sign-in, when
  a shortcut may still hold it.
- The app doesn't create YouTube playlists for any account yet, so the
  Guest's Save menu lists Watch Later and any own playlists without a New
  Playlist entry. The library keeps own YouTube playlists for import and a
  later create action. *Amended 2026-12-05:* adding the Guest's library to
  a Google account creates its own playlists there as private playlists
  ([ADR-0072](0072-moving-the-guest-library.md)).
- The Guest's subscriptions feed is empty until feeds built from its
  subscriptions arrive. *Amended 2026-12-05:* they did, in
  [ADR-0071](0071-guest-feeds.md).
- New account methods on either client need a Guest answer, or an explicit
  decision that they stay Google-only.
