# ADR-0059: A Chrome extension opens YouTube links in Specto

## Status

Accepted.

## Context

Clicking a YouTube or YouTube Music link in Discord, Notes or any other app opens it in the default
browser. The user wanted browser extensions, one for Chrome and one for Safari, that hand such
links to Specto instead.

Specto already registered `specto://` and opened music.youtube.com, youtube.com/watch and youtu.be
links through `URLHandler`, but it only played songs and single videos: playlist, album and artist
links were parsed and dropped, and Shorts, live, embed, YouTube playlist and channel links and
timestamps weren't parsed at all. Videos opened in the floating window.

What each browser allows an app without an Apple Developer ID (Specto's releases are ad-hoc
signed, see [ADR-0058](0058-secrets-in-the-app-container.md)):

- **Safari** runs a Safari Web Extension only from inside a signed app. An ad-hoc signed app's
  extension shows up only with Developer → "Allow unsigned extensions", which Safari turns off
  again every time it quits. Signing with a free Apple ID's personal team doesn't help, and Safari
  26's temporary extensions are removed when Safari quits or after a day. Safari 18.4 and later
  accept extensions in apps signed with a Developer ID and notarized, and the Mac App Store works
  too; both need the Apple Developer Program.
- **Chrome** loads an unpacked extension from a folder in developer mode, and keeps it while
  developer mode stays on. Since Chrome 137 the `--load-extension` switch no longer works in
  Chrome itself, so an app can't install one for the user; the user loads it on
  chrome://extensions. The Chrome Web Store would make it one click, for a developer account, a
  fee and a review.

The default browser on the maintainer's Mac is Safari, so a Chrome extension alone doesn't cover
links clicked in other apps there. A small "link opener" helper set as the default browser, which
sends YouTube links to Specto and everything else on to the real browser, would cover every
browser without signing. The user chose the Chrome extension only.

## Decision

- **A Manifest V3 Chrome extension, "Open in Specto", ships inside Specto's resources**
  (`Sources/Specto/BrowserExtensions/Specto for Chrome`, copied into `Specto_Specto.bundle`). Chrome
  loads it from there, so a Specto update brings the extension's update, which Chrome picks up when
  it restarts. It asks for `storage` only, plus the four YouTube hosts its content script runs on.
- **A content script decides at `document_start`**, before the page loads, on youtube.com,
  m.youtube.com and music.youtube.com (youtu.be redirects there). It hands over videos (`/watch`,
  `/shorts/`, `/live/`, `/embed/`), YouTube playlists (also `/embed/videoseries`) and `/channel/UC…`
  channels (also `/embed/live_stream?channel=`), and YouTube Music
  songs, playlists, albums and artists. Everything else, such as home, search or `@handle` channels,
  stays in the browser. It leaves a page alone when the referrer is YouTube itself (or Google's
  sign-in), so YouTube still works in Chrome, and when the page was reloaded or reached with
  Back/Forward, which is how the user watches a link in the browser after all. To hand a page over,
  it stops the load, shows a short notice with "Watch here instead", and navigates to
  `specto://open?url=<the link>`.
- **The tab closes once Specto has the focus.** Chrome asks "Open Specto?" the first time for each
  site, in a prompt that belongs to the tab, so closing the tab while it waits would dismiss the
  prompt and lose the link. The background worker closes a handed-over tab, or goes Back in one
  that had a page before, only when `chrome.windows.onFocusChanged` reports that Chrome lost the
  focus within five seconds of the hand-over: Specto comes forward that fast once Chrome may open
  it, or right after the user clicks Open. Focus lost later means the user switched apps with the
  prompt still waiting (testing showed this happens), and the tab stays; at worst a tab showing
  the notice is left behind. It also acts only on a tab that still shows the page it handed over:
  one the user reloaded or kept using stays. The notice is text only, so no extension file has to
  be web-accessible (an unpacked extension's ID follows from its path, so pages could detect it).
  The toolbar button pauses and resumes the hand-over.
- **Specto parses links in one place.** `URLHandler` learns the new shapes, timestamps (`t=`,
  `start=`, `#t=`, read with overflow checks since links are untrusted) and `specto://open?url=`,
  which takes only http(s) links and doesn't unwrap another `specto://` link. `links.js` is plain ES5 without browser APIs, so a unit test runs it in
  JavaScriptCore and checks that every link it hands over opens the right page in `URLHandler`.
- **Links open pages, not only playback.** `IncomingLinkAction` maps a link to an action for the
  app mode: a YouTube video plays as a song in YouTube Music Only, a song as a video in YouTube
  Only. A page without a counterpart on the side shown (a YouTube Music album or library artist in
  YouTube Only) can't open; since the extension can't know the app mode and its tab is gone by
  then, Specto comes forward and says so in a toast instead of doing nothing. `IncomingLinkNavigator`
  holds the page until a stack takes it: music pages go onto the section on screen through the
  player bar host's navigation action (the same stack as the bar's artist and album links), and
  YouTube pages onto the YouTube store's path, which survives source switches. Videos now open
  their watch page in the main window, like a notification does, instead of the floating window;
  a timestamp starts playback there first, and the watch page adopts it. Such a video starts with
  a placeholder title, which the watch page's loaded title replaces for the player bar, Now
  Playing and Discord.
- **Settings → Extensions → Browser Extensions** has a row for Chrome and one for Safari. Chrome's
  Install… opens a guide: paste chrome://extensions into Chrome's address bar (a button copies it
  and brings Chrome forward) and turn on developer mode; drag the folder, shown in the guide, onto
  the page (a button copies its path for Load unpacked and ⌘⇧G); check the switch; and tick
  "Always allow" in Chrome's prompt. The sandbox doesn't let Specto hand a chrome:// address to
  Chrome or reveal a folder inside the app in Finder (both fail without a sandbox exception), so
  the guide copies the address and offers the folder to drag itself. It also says what keeps the
  extension working: leave developer mode on, keep Specto in Applications under its name, and
  restart Chrome after a Specto update. Safari's row says it needs a Developer ID-signed Specto.

## Consequences

- The Chrome extension is a one-time setup in developer mode, and stops working if the user turns
  developer mode off, moves or renames Specto, or deletes it. Chrome may remind the user that
  developer-mode extensions are on.
- Any web page can open a `specto://open` link, as it could open `specto://play` before. The worst
  it can do is open a YouTube page or start a video in Specto.
- Safari gets nothing until Specto is signed with a Developer ID. Then a Safari Web Extension can
  reuse `links.js` and the content script. The link opener helper remains the way to cover links
  from other apps in any browser without signing.
- `@handle` channel links stay in the browser: opening them needs YouTube's URL resolver, which
  Specto doesn't call yet.
