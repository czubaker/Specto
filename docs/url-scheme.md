# URL Scheme and YouTube Links

Specto supports deep links for opening content directly from other apps, scripts, or the command line. There are two URL families:

- `specto://...` custom-scheme links for YouTube Music content, and `specto://open?url=…` for any supported web link
- Regular YouTube links (videos, Shorts, live streams, playlists, channels) routed into the YouTube source

The Chrome extension in Settings → Extensions → Browser Extensions sends YouTube and YouTube Music links that Chrome is about to open to Specto through `specto://open` ([ADR-0059](adr/0059-chrome-extension-opens-links-in-specto.md)).

## YouTube Music Custom Scheme

### Play a Song

Play a song by its YouTube Music video ID:

```bash
open "specto://play?v=VIDEO_ID"
```

### Open Music Content

`URLHandler` can parse these custom-scheme routes:

| URL | Parsed content |
|-----|----------------|
| `specto://play?v=VIDEO_ID` | Song playback through YouTube Music |
| `specto://playlist?list=PLAYLIST_ID` | Music playlist |
| `specto://album?id=ALBUM_ID` | Music album |
| `specto://artist?id=CHANNEL_OR_LIBRARY_ARTIST_ID` | Music artist |
| `specto://open?url=PERCENT_ENCODED_LINK` | Whatever the wrapped `https://` YouTube or YouTube Music link opens |

Songs start playing with their radio; playlists, albums and artists open their page on the music section on screen. In YouTube Only mode, music links open on the YouTube side where they can (a song as a video, a playlist or `OLAK…` album as a YouTube playlist, a `UC…` artist as a channel).

## YouTube Music Web Links

Specto also recognizes common `music.youtube.com` URLs:

| URL | Parsed content |
|-----|----------------|
| `https://music.youtube.com/watch?v=VIDEO_ID` | Song playback through YouTube Music |
| `https://music.youtube.com/playlist?list=PLAYLIST_ID` | Music playlist |
| `https://music.youtube.com/browse/MPRE...` / `OLAK...` | Music album |
| `https://music.youtube.com/channel/UC...` | Music artist |
| `https://music.youtube.com/browse/MPLAUC...` | Library artist |

## Regular YouTube Links

Regular YouTube links switch Specto to the YouTube source. Videos open their watch page in the main window, from the link's timestamp (`t=90`, `t=1m30s`, `start=30`, `#t=2m`) when it has one; playlists and channels open their page. In YouTube Music Only mode, videos play as songs and playlists and channels open on the music side. From Terminal, target the app explicitly so macOS does not hand the HTTPS URL to the default browser:

```bash
open -a Specto "https://www.youtube.com/watch?v=VIDEO_ID"
open -a Specto "https://youtu.be/VIDEO_ID?t=90"
```

| URL | Parsed content |
|-----|----------------|
| `https://www.youtube.com/watch?v=VIDEO_ID` | YouTube video |
| `https://youtu.be/VIDEO_ID` | YouTube video |
| `https://www.youtube.com/shorts/VIDEO_ID`, `/live/VIDEO_ID`, `/embed/VIDEO_ID` | YouTube video |
| `https://www.youtube.com/playlist?list=PLAYLIST_ID` | YouTube playlist |
| `https://www.youtube.com/channel/UC...` | YouTube channel |

Recognized hosts are `youtube.com`, `www.youtube.com`, `m.youtube.com`, and `youtu.be`. Other YouTube pages, including `@handle` channel links, are ignored by the URL handler.

## Usage Examples

### From Terminal

```bash
# Play a YouTube Music song
open "specto://play?v=VIDEO_ID"

# Open a regular YouTube video in YouTube mode
open -a Specto "https://www.youtube.com/watch?v=VIDEO_ID"
```

### From AppleScript

```applescript
do shell script "open 'specto://play?v=VIDEO_ID'"
do shell script "open -a Specto 'https://youtu.be/VIDEO_ID'"
```

### From Shortcuts

Use the "Open URLs" action with `specto://play?v=VIDEO_ID`. For regular YouTube HTTPS links, use a "Run Shell Script" action with `open -a Specto "https://youtu.be/VIDEO_ID"` so the link is sent to Specto instead of the default browser.

## See Also

- [YouTube Mode](youtube.md) — Regular YouTube source architecture and playback behavior
- [Playback System](playback.md) — YouTube Music WebView playback
- [AppleScript Support](applescript.md) — Automate playback with scripts, Raycast, Alfred, and Shortcuts
