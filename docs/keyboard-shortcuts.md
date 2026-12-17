# Keyboard Shortcuts

Specto provides keyboard control for playback and navigation while preserving standard macOS window shortcuts.

## Playback

| Shortcut | Action                              |
| -------- | ----------------------------------- |
| `Space`  | Play / Pause                        |
| `⌘→`     | Next track                          |
| `⌘←`     | Previous track                      |
| `⌘↑`     | Volume up                           |
| `⌘↓`     | Volume down                         |
| `⌘S`     | Toggle shuffle (off/on; the player-bar control also cycles to Smart Shuffle) |
| `⌘R`     | Cycle repeat mode (Off → All → One) in YouTube Music; in YouTube it reloads the page (see Navigation) |
| `⇧⌘M`    | Switch to Mini Player               |
| `Esc`    | Close the full screen Now Playing view |

Mute is still available from the Playback menu and AppleScript, but Specto intentionally does not assign a default mute shortcut so the native macOS minimize shortcut (`⌘M`) continues to work. While a YouTube video is what plays, the Playback menu's Volume Up, Volume Down and Mute change the video's volume; Mute silences it and Unmute brings back the level it had.

`Space` also toggles playback while the sidebar or the queue panel has focus in the main window. It still types a space in text fields, and a focused button or card keeps `Space` for activation.

Playback shortcuts are source-aware where both sources implement an equivalent action: play/pause, skip, seek, and volume route to regular YouTube when a YouTube video was the last active playback source. Shuffle, repeat, queue, and lyrics remain YouTube Music concepts.

On iPad, a window with the Mac's player bar has some of these commands in the menu
bar, with the same keys: Play/Pause, Next, Previous and, in YouTube Music, Repeat;
Back, Forward, Refresh, `⌘1`–`⌘3`, the source switch and Search from Navigation
below; and YouTube's grid zoom, `⌘+` / `⌘=`, `⌘−` and Actual Size, where a pinch on
a grid zooms too. It has no other shortcuts ([docs/mobile.md](mobile.md)).

### Shorts

On YouTube's Shorts page, while it has the keyboard:

| Shortcut | Action |
| -------- | ------ |
| `↓` / `Page Down` | Next short |
| `↑` / `Page Up` | Previous short |
| `Space` | Play / Pause the short (starts the one on screen if none plays) |

A scroll moves one short. A short starts only after one of these, a click, or a
pick of the Shorts tab; `⌘↑` and `⌘↓` change its volume once it plays
([ADR-0084](adr/0084-shorts-on-the-mac.md)).

## Navigation

| Shortcut | Action           |
| -------- | ---------------- |
| `⌘[`     | Back             |
| `⌘]`     | Forward          |
| `⌘1`     | Go to Home       |
| `⌘2`     | Go to Explore    |
| `⌘3`     | Go to Library    |
| `⌘F`     | Go to Search     |
| `⌘K`     | Open Command Bar (YouTube Music, signed in to an account; dimmed elsewhere) |
| `⌘R`     | Refresh the current page (YouTube) |
| `⇧⌘R`    | Refresh the current page (both)  |
| `⇧⌘Y`    | Switch source (YouTube Music ⟷ YouTube) |
| `⌘+` / `⌘=` | Zoom in on YouTube's video grids |
| `⌘−`     | Zoom out on YouTube's video grids |

Navigation shortcuts route to the active source's equivalent destination:
in YouTube mode, `⌘1`/`⌘2`/`⌘F` go to the YouTube Home/Explore/Search
surfaces and `⌘3` goes to Playlists. They work whether or not the section is
one of the toolbar's tabs. `⌘F` opens Search and puts the cursor in its field,
or, on Search, goes back to its first page, in YouTube as in YouTube Music;
it never closes Search. The
toolbar's Search button opens it the same way, and a second click leaves it
the way it came: back to the tab, and the page on it, that Search covered.

`⌘[` and `⌘]` (View → Back and Forward) do what the toolbar's Back and Forward
buttons do, as in Safari and Finder. Forward opens again the pages Back closed,
until a new page is opened, another tab is picked, or the source changes.

View → Refresh reloads the page on screen, as Refresh in the account menu does.
In YouTube mode its shortcut is `⌘R`, as in a browser, since `⌘R` is only
Repeat in YouTube Music; `⇧⌘R` works in both. In YouTube Music it refreshes
the page that offers it: Home's feed (bypassing its cached suggestions),
Explore, Charts, Moods & Genres, New Releases, Podcasts, Liked Music, Library,
History, and artist, playlist, and mood pages; it dims elsewhere. In YouTube it
reloads a feed, channel, playlist, search, or the watch page, whose player also
loads again and picks up where it was (a live stream rejoins the broadcast).
There's no pull to refresh.
`⌘+` and `⌘−` (View → Zoom In / Zoom Out) make the cards of YouTube's grid
pages (Home, Subscriptions, Explore, channels, playlists, History) larger or
smaller without changing the rest of the app; the watch page, Search, and
Shorts keep their size. View → Actual Size goes back to the standard size. `⌘0` stays Window → Specto, so Actual Size has
no shortcut.

On a trackpad, swipe right to go back a page and left to go forward, as in a
browser. The gesture follows "Swipe between pages" in System Settings →
Trackpad (two or three fingers) and can be turned off in Settings → General →
Swipe to Go Back.

With macOS Keyboard navigation enabled, `Tab` moves between shelf cards and each
song's Like/Unlike control. `⇧Tab` moves in reverse. `Return` or `Space` activates
the focused card or toggles the focused Like/Unlike control.

On a YouTube video, `F`, double-clicking the video and the player bar's full view
button put the window in full screen, the same as the green button (ADR-0066).
In full screen, the watch page's video fills the screen and the rest of the page
scrolls up from below it. While the video plays, the player bar on it fades out
with the cursor when the pointer rests, and the toolbar stays hidden until the
pointer reaches the top of the screen; paused, both stay. `Esc` leaves full screen,
also when the window was already full screen before the video opened.

With **Show Controls on Video** on (Settings → YouTube), any key press outside a
text field reveals the watch page's on-video controls for a few seconds. With
Keyboard navigation enabled, `Tab` keeps them up so focus can move into them,
until the pointer moves over the video again.
