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
    lack. A song the incoming playlist holds more often than the Guest's is
    added as many more times, so repeats survive and a second import adds
    nothing. An added entry whose ID the playlist already uses, as when the
    Guest removed an earlier occurrence of that song, gets a new ID, so
    each entry can still be removed on its own.
  - Saved playlists merge by playlist key, albums by ID or library target,
    artists by channel.
  - Dated lists are sorted newest first again.
  - History merges by video and time to the whole second, since a file
    keeps less precision than memory, and is trimmed to the usual limit. An
    incoming watch with no position takes the position of the Guest's
    newest entry for that video, even when that is 0 because the video was
    started over.
  - Importing the same thing twice adds nothing the second time. Nothing
    is changed while the library's file is protecting itself after a read
    error (ADR-0069); the sheet says so. When an import changes only what
    is already there, such as dislikes, the sheet says the library was
    updated rather than that there was nothing new.
- **Library file.** Export writes the Guest's library and history as one
  JSON file, "Specto Guest Library YYYY-MM-DD.json", with
  `"format": "specto.guest-library"` and a version. Import refuses other
  JSON and files from a newer version, rather than reading them in part.
  The file holds no cookies or account data, only what the Guest keeps.
  Export is refused while the Guest's library or history couldn't be read
  from this Mac, so a damaged file isn't saved as an empty backup; a
  library that loaded and is empty is exported.
- **Google Takeout.** The person unzips the export and chooses its folder
  (or files). Takeout names files and CSV headers in the account's
  language, so each file is recognized by what it holds, not by its name:
  - subscriptions (`Channel ID, Channel URL, Channel Title`) become
    channels;
  - each playlist's videos (`Video ID, Playlist Video Creation Timestamp`)
    become an own playlist, titled from its file and identified by its
    playlist ID, so a second import merges into it. The ID comes from an
    older file's details row, or from the playlists list in the same
    folder, matched by title; Takeout may translate the "-videos" ending of
    the file name too, so "Výlet-videa" matches a listed "Výlet". Each
    folder's list is used only for the files beside it, so two exports
    chosen together don't lend each other IDs, and a title listed twice in
    one folder names no ID. A file with no ID is known by a hash of its
    title and the video added to it first, with the second it was added.
    The first video is the one with the earliest full time; videos added
    at the same time are ordered by their IDs, so the rows' order doesn't
    matter. That comes from the file alone, so the ID doesn't change with
    the other files chosen, and a later export of the same playlist keeps
    it as songs are added. It changes if that first video is removed from
    the playlist. Two playlists with one title stay apart unless their
    first videos and the seconds those were added also match: then they
    merge into one. The older layout, with the
    playlist's details above its videos and times such as
    `2019-01-01 12:00:00 UTC`, is read too;
  - the liked videos, Watch Later, and liked music playlists go to those
    lists. They are recognized by their playlist IDs whenever a file has
    one: `LL…` for liked videos, `WL…` for Watch Later, `LM` for liked
    music, which work in every language. Without an ID, only the English
    titles "Liked videos", "Watch later" and "Liked music" are recognized;
    no translated titles are guessed, so in another language such a file
    comes in as an ordinary playlist. Whether newer exports' playlists list
    names these three hasn't been confirmed, so the English titles stay as
    the fallback;
  - music library songs (`Video ID, Song Title, Album Title, Artist Name …`)
    become one own playlist, "Library Songs";
  - `watch-history.json` goes to History, YouTube Music's entries to the
    songs' history and the rest to videos;
  - history saved as HTML is noticed but not read: the sheet asks for a
    JSON export. Search history and unknown files are skipped.

  The sheet's Playlists picker chooses whether playlists go to the
  Guest's YouTube Music or YouTube playlists. It starts on the app the
  window shows. Reading runs off the main actor, with limits of 5,000 files
  and 512 MB per file, and Stop ends it between files and inside a large
  CSV. A file that is too large or can't be read is counted as failed, and
  the sheet says how many. Playlists the list names without a videos file
  aren't created: Takeout changes some characters in file names, so such a
  playlist may be one already read under another title, and creating it
  would add an empty duplicate. The music library songs file is told from
  other per-video files by its fourth column, "Artist Name 1", which is
  numbered in every language. The formats come from Google's Data
  Portability schema reference and public reports; the tests use only
  synthetic files.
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
  and skipped: liked songs keep the pages already read, and a playlist
  YouTube Music can't read is tried on YouTube. The result merges into the
  Guest, and the account's own playlists it copied are entered in the
  ledger below, so they aren't sent back.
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
  - Creating a playlist is the one request that isn't idempotent, so it
    skips the client's automatic retry. The client says when the request
    is about to go out, after its API key and headers are ready. An error
    before that, such as the API key not loading, changed nothing: it
    counts as failed and the playlist can be sent again. After it, only a
    clear refusal does the same: a 4xx answer, an expired session, or no
    connection at all. Anything else leaves the outcome unknown, such as a
    timeout, a dropped connection, a server error, or a success answer
    that can't be read, and the playlist may already exist. Sending stops,
    the sheet names the playlist and asks the person to check YouTube, and
    the playlist is entered in the ledger, so it isn't sent again
    automatically. Right before the request goes out, the ledger marks the
    playlist pending; the mark is cleared on a refusal and becomes a record
    otherwise. A mark left because Specto quit before the answer came
    counts as on the account, so the next plan skips that playlist without
    a notice. Stop and account changes don't cut a create short: one already
    sent runs until its answer comes or the client's timeouts end it: 15
    seconds without data, or 30 seconds for the whole request. Stop can
    therefore wait up to 30 seconds. An answer settles
    the outcome; a timeout leaves it unknown, and the playlist is treated
    as one that may exist. A playlist YouTube did create is
    entered in the ledger as soon as the request returns, even when Stop
    or an account change lands during it. The client logs playlist titles
    as private.
  - An expired session ends the account boundary like a sign-out does, so
    the request's error comes back as a cancellation. The sender and the
    copier keep the client's own error, so an expiry asks for a new
    sign-in rather than saying the transfer stopped.
  - Each own playlist is created on an account once, and one plan creates
    it once even when it sits under one ID in both the YouTube Music and
    the YouTube playlists, as a playlist copied from both apps can. That
    create carries the videos of both copies.
    `GuestPlaylistLedger`
    keeps, per account, the Guest playlists the account already has: those
    created there, and those copied from it by Copy to the Guest. The plan
    skips them, so sending again after Stop or a new sign-in, or sending a
    copied library back, doesn't make duplicates. Likes, saves, and
    subscriptions need no record: YouTube ignores one it already has. The
    ledger is kept in UserDefaults, keyed by the account's durable scope
    ID, the opaque one its favorites use, never by an account ID or email.
    That ID can still be unknown just after a sign-in, so Copy to the Guest
    and Add Guest Library stay off until it is; the file and Takeout
    transfers don't need it. The plan, its confirmation, and the record all
    use the ID the plan was made for, and confirming after the account
    changed sends nothing.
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
- A playlist whose creation was cut off after it went out is never resent
  by itself, including when Specto quit while it was under way. If YouTube
  didn't get it after all, the person has to recreate it there.
- If the account changes while a create is under way, the client drops the
  answer for the old account before reading it, so even a clear refusal
  comes back as a cancellation. The playlist is then treated as one that
  may exist: it is entered in the ledger for the account it was sent to,
  and the sheet names it so the person can check. Keeping the refusal
  would need the shared request path to read answers past its identity
  check, which it doesn't do for any request.
- Two Takeout playlists without IDs, with the same title, the same first
  video, and that video added in the same second, merge into one. Nothing
  is lost: the merged playlist holds the videos of both. No further
  detail tells them apart without making the ID depend on more of the
  playlist, which would split one playlist across later exports.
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
