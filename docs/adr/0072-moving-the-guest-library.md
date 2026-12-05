# ADR-0072: Moving the Guest's library

## Status

Accepted.

## Context

The Guest keeps its library on this Mac (ADR-0069): likes, playlists,
subscriptions, saved albums and podcasts, Watch Later, and history, for
YouTube Music and YouTube. That library couldn't leave the Mac, and a
Google account's library couldn't come into it. People who want to stop
using a Google account, try the app without one first, or move to another
Mac had no way to take what they built with them.

Google Takeout exports a YouTube library as files, which gives a way in for
people who don't want to sign in to the app at all.

## Decision

Move Library is a sheet opened from the account menu, which is shown
signed out, as the Guest, and with a Google account. It holds four
transfers. All of them use the API clients and existing endpoints; nothing
goes through a WebView.

- **Merge, never replace.** Everything that comes into the Guest is merged
  by `GuestLibraryMerge`:
  - A like or dislike the Guest made wins over an incoming one.
  - Own playlists merge by their local ID and gain the songs or videos they
    lack, once each.
  - Saved playlists merge by playlist key, albums by ID or library target,
    artists by channel.
  - Dated lists are sorted newest first again.
  - History merges by video and time, and is trimmed to the usual limit.
  - Importing the same thing twice adds nothing the second time. Nothing
    is changed while the library's file is protecting itself after a read
    error (ADR-0069); the sheet says so.
- **Library file.** Export writes the Guest's library and history as one
  JSON file, "Specto Guest Library YYYY-MM-DD.json", with
  `"format": "specto.guest-library"` and a version. Import refuses other
  JSON and files from a newer version, rather than reading them in part.
  The file holds no cookies or account data, only what the Guest keeps.
- **Google Takeout.** The person unzips the export and chooses its folder
  (or files). Takeout names files and CSV headers in the account's
  language, so each file is recognized by what it holds, not by its name:
  - subscriptions (`Channel ID, Channel URL, Channel Title`) become
    channels;
  - each playlist's videos (`Video ID, Playlist Video Creation Timestamp`)
    become an own playlist, titled from its file and identified by the
    playlist ID from the playlists list, or by a hash of the title, so a
    second import merges into it. The older layout, with the playlist's
    details above its videos and times such as `2019-01-01 12:00:00 UTC`,
    is read too;
  - the liked videos, Watch Later, and liked music playlists go to those
    lists, matched by their English file titles;
  - music library songs (`Video ID, Song Title, Album Title, Artist Name …`)
    become one own playlist, "Library Songs";
  - `watch-history.json` goes to History, YouTube Music's entries to the
    songs' history and the rest to videos;
  - history saved as HTML is noticed but not read: the sheet asks for a
    JSON export. Search history and unknown files are skipped.

  The sheet's Playlists picker chooses whether playlists go to the
  Guest's YouTube Music or YouTube playlists. It starts on the app the
  window shows. Reading runs off the main actor, with limits of 5,000 files
  and 512 MB per file, and Stop ends it between files. The music library
  songs file is told from other per-video files by its fourth column,
  "Artist Name 1", which is numbered in every language. The formats come from Google's Data Portability
  schema reference and public reports; the tests use only synthetic files.
- **Copy to the Guest** (Google account signed in). `GoogleLibraryCopier`
  reads the account's library with the read-only calls the Library pages
  already use:
  - YouTube Music: liked songs, the library's playlists, albums, artists,
    and podcasts. Playlists the account owns are copied with their songs as
    own playlists; others become saved playlists. Liked Music, Episodes for
    Later, Liked Videos, and Watch Later aren't copied as playlists.
  - YouTube: subscriptions, Liked Videos, Watch Later, and the account's
    playlists not already copied. Only the first page of each video
    playlist that the app loads is copied.

  Every read runs under the library's account boundary. The copy stops if
  the account changes, and a read that fails for another reason is counted
  and skipped. The result merges into the Guest.
- **Add Guest Library** (Google account signed in). This is the only
  transfer that changes a Google account, so it asks first:
  - `GuestLibraryUploadPlan` works out every change before anything is sent.
    The confirmation names the account, says what will happen, and that
    YouTube can undo it only item by item.
  - Likes, Watch Later, subscriptions, saved playlists, and albums are sent;
    own playlists, from either app, become new private playlists with their
    songs. Dislikes and history stay on this Mac: YouTube keeps history only
    as videos play.
  - What YouTube keeps once for both apps is sent once: a song liked in
    both, an artist that is also a subscribed channel, a playlist saved in
    both.
  - Requests go one at a time, oldest first, 250 ms apart. Sending stops if
    the account changes or the person presses Stop, and asks for a new
    sign-in if the session expires. Failed items are counted.
  - Each own playlist is created on an account once. `GuestPlaylistLedger`
    keeps, per account, the Guest playlists the account already has: those
    created there, and those copied from it by Copy to the Guest. The plan
    skips them, so sending again after Stop or a new sign-in, or sending a
    copied library back, doesn't make duplicates. Likes, saves, and
    subscriptions need no record: YouTube ignores one it already has. The
    ledger is kept in UserDefaults, keyed by the account's opaque content
    scope ID, never by an account ID or email.
  - The Guest keeps its library. After anything is sent, the API cache and
    URL cache are cleared, so the account's pages show the change.
  - The Guest itself can't send: the button needs a signed-in Google
    account.
- The tour's account menu step mentions moving the library, at revision
  1.6.0 (ADR-0067).

## Consequences

- A Guest library can move to another Mac through a file, and can be
  started from a Google Takeout export without signing in.
- A Google account's library can be copied into the Guest and the Guest's
  added to an account. After a copy, the library stays on this Mac when
  the account signs out.
- Adding to an account is a live write to YouTube. Tests cover it with mock
  clients only; it was not run against a real account during development.
- An item YouTube refuses, such as a saved playlist that is gone, counts
  as failed without stopping the rest.
- Takeout's music library songs file is described only in public reports,
  not in Google's schema reference. If Google changes it, those songs are
  skipped and the rest of the export still reads.
- Every playlist in a Takeout export becomes an own playlist of the
  Guest's. Sent to the account it came from, it is created there again:
  the ledger can't know which account a Takeout export belongs to.
- A playlist the ledger lists isn't sent to that account again, even after
  it is deleted there or the Guest adds songs to it.
- Video playlists longer than the first page the app loads are copied in
  part.
