# Architecture Decision Records

This directory contains Architecture Decision Records (ADRs) for the Specto project. ADRs before [ADR-0056](0056-kaset-becomes-specto.md) were written when the app was named Kaset and keep that name.

## What is an ADR?

An ADR is a document that captures an important architectural decision made along with its context and consequences. ADRs help:

- **Preserve context** for why decisions were made
- **Onboard new team members** faster
- **Avoid repeating discussions** about past decisions
- **Document trade-offs** considered during design

## Format

Each ADR follows this format:

```markdown
# ADR-NNNN: Title

## Status
[Proposed | Accepted | Deprecated | Superseded by ADR-XXXX]

## Context
What is the issue that we're seeing that is motivating this decision?

## Decision
What is the change that we're proposing and/or doing?

## Consequences
What becomes easier or more difficult because of this change?
```

## Index

| ADR | Title | Status |
|-----|-------|--------|
| [0001](0001-webview-playback.md) | WebView-Based Playback | Accepted |
| [0002](0002-protocol-based-services.md) | Protocol-Based Service Design | Accepted |
| [0003](0003-modular-api-parsers.md) | Modular API Response Parsers | Accepted |
| [0004](0004-streaming-foundation-models.md) | Streaming Responses for Foundation Models | Accepted |
| [0005](0005-foundation-models-architecture.md) | Foundation Models Architecture | Accepted |
| [0006](0006-swift-testing-migration.md) | Swift Testing Migration | Accepted |
| [0007](0007-sparkle-auto-updates.md) | Sparkle Auto-Updates | Accepted |
| [0008](0008-nonisolated-network-helpers.md) | Nonisolated Network Helpers for MainActor Classes | Accepted |
| [0009](0009-prompt-request-workflow.md) | Prompt Request Workflow | Accepted |
| [0010](0010-airplay-fix.md) | Fix AirPlay for WebView-Based Playback | Implemented (with known limitations) |
| [0011](0011-scrobbling-support.md) | Scrobbling Support (Last.fm) | Accepted |
| [0012](0012-synced-lyrics-architecture.md) | Synced Lyrics Provider Architecture | Accepted |
| [0013](0013-localization-strategy.md) | Localization Strategy (String Catalogs) | Proposed |
| [0014](0014-extensions.md) | Extensions — User-Managed Web Extensions | Accepted |
| [0015](0015-command-bar-local-first-routing.md) | Command Bar Local-First Routing | Accepted |
| [0016](0016-staged-command-parsing-and-queue-analysis.md) | Staged Command Parsing And Queue Analysis | Accepted |
| [0017](0017-equalizer.md) | 6-Band Equalizer via Core Audio Process Tap | Implemented |
| [0018](0018-artist-page-episodes.md) | Artist Page — Episodes, Singles, Playlists, Podcasts, Related Artists | Accepted |
| [0019](0019-podcasts-availability.md) | Region-Aware Podcasts Tab Visibility | Implemented |
| [0020](0020-youtube-source-toggle.md) | Native YouTube Client Behind a Source Toggle | Accepted |
| [0021](0021-liquid-glass-sidebar-slide-under.md) | Liquid Glass Sidebar Slide-Under | Accepted |
| [0022](0022-youtube-home-sections.md) | YouTube Home Sections — Continue Watching + Personalized Topic Rails | Accepted |
| [0023](0023-brand-account-history-session-switch.md) | Brand-Account History via WebView Session-Identity Switch | Accepted |
| [0024](0024-logged-in-guest-mode.md) | Logged-In Guest Mode | Superseded in part by [0069](0069-guest-library-on-this-mac.md) |
| [0025](0025-smart-shuffle.md) | Smart Shuffle (tri-state shuffle with interleaved recommendations) | Accepted |
| [0026](0026-generation-scoped-web-playback-bridge.md) | Generation-Scoped Web Playback Bridge Events | Accepted |
| [0027](0027-native-music-playback-intents-and-queue-entry-identity.md) | Native Music Playback Intents and Queue-Entry Identity | Accepted |
| [0028](0028-ordered-semantic-music-search-results.md) | Ordered Semantic YouTube Music Search Results | Accepted |
| [0029](0029-now-playing-tracklist-provider.md) | Shared Now-Playing Mix Tracklist Provider | Accepted |
| [0030](0030-account-scoped-favorites.md) | Account-Scoped Favorites Persistence | Accepted |
| [0031](0031-saved-album-library-reconciliation.md) | Saved-Album Library Identity and Reconciliation | Accepted |
| [0032](0032-youtube-ask-gemini.md) | Watch-Scoped YouTube Ask Gemini | Accepted; fixed WEB profile enabled in production |
| [0033](0033-login-passkey-suppression.md) | Suppress Passkey Detection in the Login WebView | Accepted |
| [0034](0034-replace-playback-navigation.md) | Replace Playback Documents Without Growing History | Accepted |
| [0035](0035-gapless-playback-native-queue.md) | Gapless Playback via YouTube Music Native Queue | Accepted |
| [0036](0036-music-audio-output-continuity.md) | Music audio output continuity | Accepted |
| [0037](0037-deferred-cookie-restoration.md) | Deferred cookie restoration | Accepted |
| [0038](0038-native-appkit-home-shelves.md) | Native AppKit cards for Home-style shelves | Accepted |
| [0039](0039-shared-item-context-menus.md) | Shared context menus per item type | Accepted |
| [0040](0040-core-animation-for-repeating-animations.md) | Core Animation for repeating animations | Accepted |
| [0041](0041-non-destructive-session-loss.md) | Non-destructive session loss | Accepted |
| [0042](0042-customizable-player-bars.md) | Customizable player bars | Accepted |
| [0043](0043-youtube-watch-page-and-bar-details.md) | Customizable YouTube watch page and player bar details | Accepted |
| [0044](0044-youtube-navigation-customization.md) | YouTube sidebar order, grid zoom, and a customizable toolbar | Accepted (toolbar superseded by 0050; sidebar by 0052) |
| [0045](0045-downloadable-addons.md) | Addons downloaded on demand | Accepted |
| [0046](0046-discord-rich-presence.md) | Discord Rich Presence from the sandbox | Accepted |
| [0047](0047-progress-bar-heatmap-and-previews.md) | "Most replayed", frame previews, and LIVE on the YouTube progress bar | Accepted |
| [0048](0048-youtube-video-summary.md) | Video summaries with Apple Intelligence | Accepted |
| [0049](0049-youtube-lyrics.md) | Lyrics beside YouTube music videos | Accepted |
| [0050](0050-toolbar-and-player-bar-customization.md) | One customization sheet for the toolbar and the player bar | Accepted (toolbar superseded by 0052) |
| [0051](0051-settings-sidebar-and-glass-controls.md) | Settings in a sidebar, and glass for secondary controls | Accepted (Settings sidebar replaced by toolbar tabs) |
| [0052](0052-tabs-instead-of-a-sidebar.md) | Tabs in the toolbar instead of a sidebar | Accepted |
| [0053](0053-corner-radius-scale.md) | One corner radius scale, and top-aligned cards | Accepted |
| [0054](0054-one-player-bar-per-window.md) | One player bar per window, shown only when needed | Accepted |
| [0055](0055-youtube-channel-header.md) | A YouTube channel header like youtube.com's | Accepted |
| [0056](0056-kaset-becomes-specto.md) | Kaset becomes Specto | Accepted |
| [0057](0057-single-now-playing-entry.md) | Single Now Playing entry | Accepted |
| [0058](0058-secrets-in-the-app-container.md) | Secrets in the app container, not the Keychain | Accepted |
| [0059](0059-chrome-extension-opens-links-in-specto.md) | A Chrome extension opens YouTube links in Specto | Accepted |
| [0060](0060-belarusian-instead-of-russian.md) | Belarusian in two scripts instead of Russian | Accepted |
| [0061](0061-homebrew-tap.md) | Specto's own Homebrew tap | Accepted |
| [0062](0062-youtube-labels-in-lacinka.md) | YouTube's labels in Łacinka | Accepted |
| [0063](0063-per-channel-audio-and-captions.md) | Per-channel audio track and captions | Accepted |
| [0064](0064-music-video-in-now-playing.md) | The music video in the full screen player | Accepted |
| [0065](0065-fast-pull-request-checks.md) | Fast pull request checks, the full matrix on main | Accepted |
| [0066](0066-youtube-full-view-in-the-main-window.md) | YouTube full view is the main window's full screen | Accepted |
| [0067](0067-specto-tour.md) | The Specto tour: first launch, and what an update changed | Accepted |
| [0068](0068-quarter-screen-window.md) | The main window fits a quarter of a MacBook screen | Accepted |
| [0069](0069-guest-library-on-this-mac.md) | The Guest keeps a library on this Mac | Accepted |
| [0070](0070-several-google-accounts.md) | Several Google accounts on one Mac | Accepted |
| [0071](0071-guest-feeds.md) | The Guest's own feeds | Accepted |
| [0072](0072-moving-the-guest-library.md) | Moving the Guest's library | Accepted |
| [0073](0073-youtube-video-shrinks-into-the-player-bar.md) | A YouTube video you leave shrinks into the player bar | Accepted |
| [0074](0074-free-the-paused-players-page.md) | Free the paused player's page while the other one plays | Accepted |
| [0075](0075-lighter-video-player.md) | The Lighter Video Player plays YouTube videos in the embed page, as an opt-in | Accepted |
| [0076](0076-haptics-only-during-gestures.md) | Haptics only during gestures, never on clicks | Accepted |
| [0077](0077-volume-slider-bar-item.md) | A Volume Slider item for the player bars, and a restyled volume popover | Accepted |
| [0078](0078-iphone-ipad-and-apple-watch.md) | Specto on iPhone, iPad and Apple Watch | Accepted; the iPhone app runs on a device, iPad and Watch in simulators only |
| [0079](0079-home-layout-on-iphone.md) | Home on iPhone and iPad is laid out by its user | Accepted; installed on a device, not seen |
| [0080](0080-shorts-play-signed-out-on-iphone.md) | A signed-in viewer's shorts play without the account on iPhone and iPad | Accepted; the first short seen playing on a device |
| [0081](0081-one-home-and-the-edge-to-edge-video.md) | One Home on Mac, iPad and iPhone, and the video from edge to edge on the Mac | Accepted; the Mac seen in a debug build, iPhone and iPad built, not seen |
| [0082](0082-youtube-tabs-keep-their-pages.md) | YouTube's tabs keep their pages, and Last Used opens the tab last on screen | Accepted; built and unit-tested, see #80 for what was seen on screen |
| [0083](0083-sponsorblock-built-into-the-mac.md) | SponsorBlock built into the Mac | Accepted |
| [0084](0084-shorts-on-the-mac.md) | Shorts on the Mac | Accepted; signed in seen in 1.13.0, 2026-12-17 |
| [0085](0085-system-picture-in-picture-on-the-mac.md) | The system's Picture in Picture on the Mac, and a pinned window on every desktop | Accepted |
| [0086](0086-downloads-on-iphone-and-ipad.md) | Downloads on iPhone and iPad, made of what YouTube's own player fetches | Accepted; seen downloading in an iPhone Air simulator and on an iPhone, and playing in the simulator with the app's requests made to fail; not yet in Airplane Mode on a device |
| [0087](0087-less-work-while-nothing-changes.md) | Less work while nothing changes, and one copy of repeated code | Accepted |
