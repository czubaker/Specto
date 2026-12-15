# ADR-0083: SponsorBlock built into the Mac

## Status

Accepted on 2026-12-15, at the user's word (Q5 of the 2026-12-14 audit: SponsorBlock on the Mac, a switch per category, from the iPhone and iPad app's implementation). The pull request says what was seen on screen before it merged.

## Context

- The iPhone and iPad app has skipped SponsorBlock's marked parts since its own release: `SponsorBlockClient` (shared) asks by the first four characters of the video ID's SHA-256, so the server never learns which video plays; a controller in the mobile app decided what to skip.
- The Mac offered SponsorBlock only as a web extension add-on (Settings › Extensions), with its own settings page inside the extension, and nothing on Specto's timeline.

## Decision

- **One controller for both.** `SponsorBlockController` moves from the mobile app to `Services/API` (not on the Watch). It skips on the player's reported position, so it works for the Mac's one YouTube player on the watch page, in the player bar and in the pop-out window. On the iPhone and iPad it also skips a song's non-music parts (their YouTube Music setting); on the Mac it follows YouTube videos only: songs play in YouTube Music's own player.
- **Settings › YouTube › Skipped Parts of Videos**: the SponsorBlock switch, on by default, and one switch per category in SponsorBlock's colors; Sponsor, Self-Promotion and Like and Subscribe Reminder are on by default, as on the iPhone. Stored under `settings.youtube.sponsorBlock.*` in the Mac's `SettingsManager` (the mobile app keeps its own keys).
- **What people see**: the skip happens the moment the video enters a marked part (not in an ad, not in a live stream, not where the marks no longer fit the video's length). A glass notice above the player bar says what was skipped for 5 seconds, with Undo, which plays that part and doesn't skip it again in this video. The player bar's timeline shows the marked parts in their colors (`PlayerBarProgressHighlight`); the iPad's bar shares the lane and shows them too.
- **Only one view reads the position**: `YouTubeSponsorBlockSkipper`, over the main window, so a playback tick redraws nothing else.
- **The add-on is no longer offered**; one already installed still shows in Settings › Extensions with a note that SponsorBlock is built in now, to be removed. While both are there, the built-in skip comes first.
- **The tour** tells of it in the player bar video's step (revision 1.12.0).
- **What goes to SponsorBlock, and when.** For each video that starts playing while the switch is on and at least one category is chosen, one request to `https://sponsor.ajay.app/api/skipSegments/<prefix>`: `<prefix>` is the first four hex characters of the SHA-256 of the video's ID, shared by many videos, and the query names the chosen categories and the action type `skip`. Nothing else: no video ID, no title, no account, no cookies (an ephemeral session with cookies off), no cache that ties one request to the next. Specto picks the video out of the answer itself. With the switch off, or no category chosen, nothing is sent at all. Changing the categories asks again for the video playing.

## Consequences

- People who used the add-on get the built-in skip at once, with the default categories, not the add-on's own choices.
- The music side doesn't skip non-music parts on the Mac; that would need SponsorBlock to follow the YouTube Music player.
- Submitting marks or voting isn't offered, on any platform.
