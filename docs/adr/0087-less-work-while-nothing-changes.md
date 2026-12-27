# ADR-0087: Less work while nothing changes, and one copy of repeated code

## Status

Accepted on 2026-12-25, at the user's word. See "Checked" for what was and wasn't measured.

## Context

An audit of the Mac, iPhone, iPad and Watch apps looked for work done while nothing on screen changes, for work done on the main actor that needn't be, and for code that repeats itself or that nothing runs. It found few single large costs and many small ones that ran all the time: scripts in the player pages that woke on every change of the page, polls that went on while playback was paused, lists that redrew every row for one, and responses of megabytes parsed on the main actor in the music client.

## Decision

1. **Both API clients parse off the main actor.** `YTMusicClient` gets the `requestParsed` that `YouTubeClient` already had: the response's bytes are cached, and deserialized and parsed in a detached task. This replaces the part of [ADR-0008](0008-nonisolated-network-helpers.md) that rejected it. `request()` stays for calls whose answer is tiny or ignored.
2. **No API key is fetched.** `YTMusicClient` used to load YouTube Music's web page before its first request, to read a key from it. The endpoints answer the same without `key=`, as `YouTubeClient` has relied on since June 2026: ten read-only requests, signed in, gave the same status and shape with and without it.
3. **A value is equal when everything in it is.** `Song` compared by its video id alone, so a list whose songs had changed (liked, title, artwork) looked unchanged, and code around it compared more fields by hand. `==` now covers every field; the hash is still the video id.
4. **Polls and observers run only while they can find something.** The lyrics clock stops while playback is paused, scrobbling watches the player only with a service connected, live chat asks only while its page is on top, and the scripts in the player pages look at the page again only when what they hold is no longer in it.
5. **The music page isn't drawn while a track plays unseen.** Music plays in a 1×1 web view at zero opacity, and WebKit decoded the video and drew the page there for as long as Specto's window was on screen. Five seconds into a track the view is hidden, which puts the page in the state it has always been in when the window is hidden or minimized. It is shown again before the next page loads and for a pause, an ad, a muted player, AirPlay, synced lyrics and the music video. Mac only: on iPhone and iPad a hidden web view hasn't been tried.
6. **Image memory has one limit per device**: 160 MB on Mac, 64 MB on iPhone and iPad, 16 MB on Watch. Images no longer pass through a second cache (`URLCache`) on their way to Specto's own.
7. **One copy instead of four.** Explore, Charts, Moods & Genres and New Releases share `MusicSectionsViewModel` and `MusicSectionsView`; the four romanizers that differed only by language are `TokenizerRomanizer`.
8. **Code that nothing runs is removed**, with its tests and strings: the tools for the language model (no session ever got them), client methods without a caller, checks for compilers and systems older than the ones Specto needs, and tests that only read back their own literals. Test files that had been left out of the build were brought back or deleted.

## Consequences

- A new call whose answer is parsed uses `requestParsed` in either client.
- Two songs with the same video id can be unequal. Code that asks "is it the same video?" compares `videoId`.
- If YouTube Music starts to ask for a key again, every call fails at once, with a 400 or 403; the key would then have to come back to `YTMusicClient`.

## Checked

On a Mac, release builds of the code before and after this change, in turn, on 2026-12-26:

| | Before | After |
|---|---|---|
| Window after launch, median of five | 0.32 s | 0.27 s |
| Instructions of the app in its first 40 s, first page open | 10,370 million | 9,120 million |
| Memory of the app on the first page | 87 MB | 80 MB |
| A song plays, window in view: instructions of the app and its page | 153 million a second | 129 and 141 million a second |
| The same half minute of a video plays, average of three runs: instructions of the app and its page | 195 million a second | 188 million a second |

- Video costs the same as before within the spread of the runs (150 to 240 million): nearly all of it is YouTube's page and WebKit.
- With the page not drawn, a song ended and the next began on time (twice, as with the page drawn), and next, previous, pause, resume and the volume at zero and back all worked.
- **Measure sound with the volume above zero.** WebKit pauses a video at volume zero when its page goes out of view, so a silent run with the window hidden measures a paused player.
- The silent output of [ADR-0036](0036-music-audio-output-continuity.md) costs about 10 million instructions a second. It stays: whether songs would still open cleanly without it can only be heard.
- iPhone, iPad and Watch were built, and not measured.
