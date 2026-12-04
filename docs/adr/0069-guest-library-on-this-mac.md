# ADR-0069: The Guest keeps a library on this Mac

## Status

Accepted. Supersedes the "browse without personalization" purpose of
[ADR-0024](0024-logged-in-guest-mode.md); its mechanics stay.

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
  without account-only fields such as feedback tokens.
- **Files** live in `Application Support/Specto/Profiles/guest/Library/`:
  `library.json`, and `history.json` (up to 10,000 plays). As in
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
  YouTube, without cookies, as for any signed-out request.
- **Metadata.** Mutations carry only IDs. The places that start a mutation
  already have the model and pass it to `GuestLibrary` as a hint. Without a
  hint, the client asks the public endpoint (`next`, an artist, playlist, or
  podcast page). If that fails, the row is a placeholder. Reading Liked Music
  or a playlist that shows placeholders retries them in the background, up to
  25 at a time.
- **Local playlist IDs** start with `specto-local:`, which no YouTube ID
  contains, so a local ID never reaches the server.
- **History** for a Google account is kept by YouTube when the player loads a
  track. `GuestHistoryRecorder` records the Guest's plays when a track is
  actually playing, once per track change.
- **Two gates.** `hasLibrary` (a Google account or the Guest) gates likes,
  playlists, the Library, History, and favorites. `hasPersonalAccount` keeps
  gating what only Google provides: saving a song with server feedback
  tokens, comments, brand accounts, the AI command bar, and, until YouTube
  has a Guest library too, YouTube's account sections.
- **Scopes.** On sign-out the Guest takes the `guest` like-status and
  favorites scopes, so its likes never mix into the primary account's cache.
  Signing in leaves them.
- The account menu says **Guest**, "Library on this Mac", in place of
  "Guest Mode", "Browse without personalization".

## Consequences

- Without a Google account, Liked Music, Library, History, and own playlists
  work, and a like in the player bar, the Dock menu, or Shortcuts sticks.
- The Guest's library lives only on this Mac. Moving it to another Mac or into
  a Google account needs the export and transfer that come later.
- The Guest's requests still carry no cookies and its playback still uses a
  temporary WebKit store (ADR-0024). That makes it harder for YouTube to tie
  the Guest to a Google account or to an earlier launch, but doesn't rule it
  out: the network address and other signals can still link them.
- A playlist kept on this Mac has a `specto-local:` ID that `YTMusicClient`
  refuses to send to YouTube, including after sign-in, when a shortcut may
  still hold it.
- YouTube's account sections (subscriptions, liked videos, Watch Later,
  playlists, history) still need sign-in until the same approach reaches
  `YouTubeClient`.
- New account methods on `YTMusicClient` need a Guest answer, or an explicit
  decision that they stay Google-only.
