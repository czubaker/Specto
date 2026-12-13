<p align="center">
  <img src="docs/images/icon.png" alt="Specto icon" width="128" height="128">
</p>

<h1 align="center">Specto</h1>

<p align="center">
  A native macOS app for YouTube and YouTube Music.<br>
  Built with Swift and SwiftUI, designed for Liquid Glass.
</p>

<p align="center">
  <a href="https://github.com/czubaker/Specto/releases/latest"><img src="https://img.shields.io/github/v/release/czubaker/Specto?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-15.4%2B-blue" alt="macOS 15.4 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/czubaker/Specto/releases/latest"><b>Download</b></a>
  &nbsp;·&nbsp;
  <a href="#with-homebrew"><b>Homebrew</b></a>
  &nbsp;·&nbsp;
  <a href="#features"><b>Features</b></a>
  &nbsp;·&nbsp;
  <a href="#private-by-design"><b>Privacy</b></a>
</p>

<p align="center">
  <img src="docs/images/screenshots/music-home.webp" alt="Specto showing YouTube Music's Home, with section tabs in the toolbar and the player bar at the bottom" width="900">
</p>

Specto puts YouTube and YouTube Music in one Mac app that looks and behaves like it belongs on macOS: section tabs in the toolbar instead of a sidebar, an account menu under your avatar, a player bar you can arrange yourself, and keyboard shortcuts for everything. Playback runs in WebKit with your own Google account, so Premium, your library, and your recommendations work as they do on the web, without the web page around them.

> *Specto* is Latin for "I watch".

## Features

### YouTube

<p align="center">
  <img src="docs/images/screenshots/youtube-watch.webp" alt="A YouTube watch page in Specto: the video, its description, and related videos beside it" width="49%">
  <img src="docs/images/screenshots/youtube-channel.webp" alt="A YouTube channel page in Specto, with its banner, About, and a grid of videos" width="49%">
</p>

- **Everything you watch, one click away** — Home, Subscriptions, Watch Later, History, Playlists, and Shorts as toolbar tabs; Explore and Liked Videos one switch away. Tabs you hide stay in the account menu.
- **A watch page made for the Mac** — chapters, a description with clickable timestamps and links, comments with replies, live chat, related videos, and an autoplay countdown you control.
- **Channel pages like youtube.com's** — banner, Subscribe, the notification bell (All, Personalized, None), the full About with links, and Home, Videos, Shorts, Live, and Playlists with sorting.
- **Search** with result filters and your search history.
- **Better than the page** — a "most replayed" heatmap and frame previews on the progress bar, rewinding live streams, picture in picture and a floating video window, audio tracks for dubbed videos, playback speed, captions, and quality.
- **Your feed, your rules** — Not interested and Don't recommend channel on any card, Play Next and Add to Queue, Watch Later and playlist toggles, Share.
- **Ask and Summary** — YouTube's own Ask on supported videos, and on-device video summaries with Apple Intelligence on macOS 26.
- **Lyrics** for music videos from LRCLib, synced to the video, only when you ask (or automatically, if you turn that on).
- **Looks** — an ambient color glow behind the video and a True Black dark mode for OLED displays.

### YouTube Music

<p align="center">
  <img src="docs/images/screenshots/now-playing.webp" alt="Specto's full screen player with the album artwork, seek bar and playback controls" width="49%">
  <img src="docs/images/screenshots/music-artist-light.webp" alt="An artist page in Specto in Light Mode, with top songs and the player bar" width="49%">
</p>

- **Your whole library** — Home, Explore, Charts, Liked Music, Library, and History as tabs; Moods & Genres, New Releases, and Podcasts when you want them.
- **Queue and lyrics** side by side with what's playing, with synced lyrics and AI explanations on macOS 26.
- **Smart Shuffle** that blends in suggestions, at a pace you set.
- **Equalizer** — a 6-band parametric EQ with presets.
- **Mini player and full-screen player**, Favorites on Home, podcasts with progress.
- **Command bar** (⌘K) — ask for music in plain language with Apple Intelligence on macOS 26.

### Made for macOS

<p align="center">
  <img src="docs/images/screenshots/quarter.webp" alt="Specto in a small window, a quarter of a MacBook screen, with tabs, artwork and the full player bar" width="49%">
</p>

- **Liquid Glass** on macOS 26 with a native fallback on macOS 15.
- **Your toolbar, your player bar** — pick and order the tabs, arrange the player bar's controls and details, choose what the watch page shows, zoom the video grid.
- **Back and Forward**, trackpad swipes, and [keyboard shortcuts](docs/keyboard-shortcuts.md) for playback and navigation.
- **System integration** — Now Playing in Control Center, media keys, the Dock menu, track notifications, and haptics on Force Touch trackpads.
- **Automation** — [Shortcuts, Siri, and Spotlight](docs/shortcuts.md), [AppleScript](docs/applescript.md), and a [`specto://` URL scheme](docs/url-scheme.md).
- **Integrations you opt into** — Last.fm scrobbling and Discord Rich Presence.
- **Add-ons, only when you want them** — [uBlock Origin Lite](https://github.com/uBlockOrigin/uBOL-home) and [SponsorBlock](https://github.com/ajayyy/SponsorBlock), downloaded from their official releases only when you turn them on and removed completely when you turn them off; other [WebKit extensions](docs/extensions.md) too.
- **20 languages** — Arabic, Belarusian (Cyrillic and Łacinka), Chinese (Simplified and Traditional), Czech, Dutch, English, French, German, Indonesian, Italian, Japanese, Korean, Polish, Portuguese, Spanish, Swedish, Turkish, and Ukrainian.
- **One app or two** — show both YouTube and YouTube Music, or just one of them.
- **Tiles anywhere** — the window gets as small as a quarter of a MacBook screen, so it fits beside other apps in tiling layouts or half the screen; the watch page turns into one column when it's narrow.
- **Light and dark**, following the system or set in View → Appearance.

### Private by design

Specto has no analytics and no telemetry. You sign in on Google's own page inside the app; your session stays on your Mac, in Specto's own sandbox, which other apps can't read without your permission. Nothing is sent anywhere except to the services you use, and to GitHub once a day when Specto looks for a new version (it downloads the list of releases and sends nothing about you; turn it off in Settings → General → Updates).

## Requirements

- macOS 15.4 or later (macOS 26 for Liquid Glass and Apple Intelligence features)
- A Google account for your subscriptions, library, and recommendations; a YouTube Premium or YouTube Music Premium subscription works as it does on the web

## Installation

### With Homebrew

```bash
brew install --cask czubaker/tap/specto
```

This installs the latest release from [Specto's tap](https://github.com/czubaker/homebrew-tap) and clears macOS's quarantine flag, so Specto opens without the warning below. Specto then updates itself, as below. `brew uninstall --zap --cask specto` removes it with its settings, sign-in and caches.

### From the DMG

1. Open the [latest release](https://github.com/czubaker/Specto/releases/latest) and download the `.dmg` file under **Assets**.
2. Open it and drag **Specto** onto **Applications**.
3. Open **Specto** from **Applications**.

Specto isn't notarized by Apple yet, so the first launch shows a warning that the app can't be verified. Allow it once in either of these ways:

- **System Settings:** try to open Specto, click **Done**, then go to **System Settings → Privacy & Security** and click **Open Anyway** next to Specto.
- **Terminal:**

  ```bash
  xattr -dr com.apple.quarantine /Applications/Specto.app
  ```

### Updates

Specto checks for a new version once a day. When there is one, it shows what's new and offers to install it: click **Install Update** and Specto restarts on the new version, with no second security warning. You can also check any time with **Specto → Check for Updates**, or have updates installed automatically from the update window. Every update is signed, and Specto installs only updates signed with its own key.

## iPhone, iPad and Apple Watch

Specto for iPhone and iPad, with an Apple Watch app inside it, lives in this repository too. It compiles the Mac app's YouTube and YouTube Music clients, its sign-in and its player (`Sources/Specto`) next to its own code (`Sources/SpectoMobile`, `Sources/SpectoWatch`, `Sources/SpectoMobileShared`), so a fix to a parser or the player reaches every device.

> [!NOTE]
> It is an early release: it runs on its maintainer's iPhone, signed in, and the iPad and Apple Watch apps have run only in Apple's simulators so far. It is not on the App Store and can't be, so you build and install it yourself with Xcode 27 or later and your own Apple account (a free one is enough). It needs iOS or iPadOS 26.1 or later, and watchOS 26 or later for the Watch app.

- **YouTube** — a tab bar you fill, a video page over the tabs that you drag down into the mini player, controls made for touch (double-tap a side to jump ten seconds, hold for double speed), Picture in Picture, AirPlay, and playback in the background and on the lock screen. Where YouTube offers a plain stream, Specto's own player takes over from the web player.
- **YouTube Music** — Home, Library and Search, a queue you arrange, a song's own page or the mini player, and Skip Non-Music Parts.
- **SponsorBlock built in**, and uBlock Origin Lite when you want it.
- **iPad** — the tabs become a sidebar.
- **Apple Watch** — signs in through your iPhone, loads over its own connection, and plays the sound of the videos YouTube offers as a plain stream; Play on iPhone for the rest.

Not there yet: lyrics, Ask, live chat and notifications have no screens on these devices; Specto's own player plays only some videos, and the Watch plays only those.

```bash
Scripts/install-device.sh    # build, sign, and install on a paired iPhone or iPad
Scripts/build-mobile.sh      # build the iPhone and iPad app, with the Watch app inside
```

[docs/mobile.md](docs/mobile.md) has the setup (`Config/Local.xcconfig`, Developer Mode, renewing a free signing profile), releases, and how to work on the apps. [ADR-0078](docs/adr/0078-iphone-ipad-and-apple-watch.md) has why they are built this way and what YouTube refuses.

## Building from source

You need Xcode 26 or later.

```bash
git clone https://github.com/czubaker/Specto.git
cd Specto
swift build                                     # build
swift test --skip SpectoUITests --no-parallel   # run the unit tests
Scripts/build-app.sh debug                      # package Specto.app into .build/app
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the architecture, coding guidelines, and how changes are reviewed.

## Credits

Specto began as a fork of **[Kaset](https://github.com/sozercan/kaset)** by Sertaç Özercan and builds on its foundations: the YouTube Music client, the WebKit playback engine, and much more. Thank you.

Some features are adapted from **[Kaset Plus](https://github.com/Yoddikko/kasetPlus)** by Yoddikko. Updates are delivered with **[Sparkle](https://sparkle-project.org)**. See [NOTICES](NOTICES.md) for third-party licenses.

## License

Specto is released under the [MIT License](LICENSE).

## Disclaimer

Specto is an unofficial app and is not affiliated with, endorsed by, or sponsored by Google or YouTube. "YouTube" and "YouTube Music" are trademarks of Google LLC.
