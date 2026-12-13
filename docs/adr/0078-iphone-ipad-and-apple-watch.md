# ADR-0078: Specto on iPhone, iPad and Apple Watch

## Status

Accepted. The three apps build from one repository and share the Mac app's data layer and YouTube
player. On 2026-12-03 the iPhone and iPad app gained its own controls over the video, Picture in
Picture, a second player for the videos YouTube offers as a plain stream, SponsorBlock, the ad
blocker add-on and YouTube Music. My own checks ran only in the iOS 27.2 and watchOS 27.2
simulators, **signed out**. The app was installed on a real iPhone (iPhone Air, iOS 27.2.1, over
the local network) the same day, and its user has run it there signed in since; what is known
from that is what they reported. The iPad and Watch apps have started on real devices
(2026-12-12 and 13) and otherwise run only in the simulators. See
[What has been checked](#what-has-been-checked).

Since 2026-12-04 the mobile apps are published from a repository of their own,
[czubaker/Specto-iOS](https://github.com/czubaker/Specto-iOS): this tree with its own README, and
releases that carry an unsigned `.ipa` (`Scripts/package-ipa.sh`, `docs/mobile.md`).

## Context

Specto is a Mac app: a SwiftPM executable of about 115,000 lines. Its maintainer uses it daily and
wants the same client on iPhone, iPad and Apple Watch.

Where those lines are decides how the port can work:

| Part | Lines | Tied to the Mac |
|------|-------|-----------------|
| Views | 44,000 | Heavily: windows, toolbar, hover, AppKit cells |
| Models, API clients and parsers | 25,000 | No |
| Sign-in and the cookie store | 6,000 | No: WebKit, which iOS has too |
| YouTube player (`YouTubePlayerService`, `YouTubeWatchWebView`) | 6,000 | Three lines of `NSView` |
| YouTube view models | 5,000 | No |
| Music player and queue | 9,000 | Through the Mac's views and Now Playing |

Three facts constrain the design:

- SwiftPM builds a Mac executable but not an iPhone app with a Watch app inside it. That takes an
  Xcode project.
- Moving the shared code into a library module would mean `public` on several hundred types (with
  written-out initializers for every model) and an `import` in about 400 files, while other work is
  in flight on the same files.
- watchOS has no WebKit: no web view to sign in to Google with, and no web player.

## Decision

### One repository, three apps, shared by target membership

`SpectoMobile.xcodeproj` holds two targets: `SpectoMobile` (iPhone and iPad) and `SpectoWatch`,
which the iPhone app carries. They compile the shared files of `Sources/Specto` **into their own
module**, next to their own sources. There is no shared library module, so nothing in the Mac app
became `public`, and the Mac app builds and ships exactly as before.

```
Sources/
  Specto/              the Mac app; its data layer and YouTube player are also compiled by the mobile apps
  SpectoMobile/        iPhone and iPad: the app, its screens, what the player needs around it
  SpectoWatch/         Apple Watch: the app, its screens, its session store
  SpectoMobileShared/  iPhone, iPad and Watch: stand-ins, the iPhone–Watch link, RemoteImage
  YouTubeAskCore/      compiled into the mobile apps' module (a SwiftPM module for the Mac)
```

`Scripts/generate-mobile-project.py` writes the project and is where the shared part is listed.
Shared folders are Xcode "synchronized" folders: a new file in `Models`, `Services/API` or
`ViewModels/YouTube` joins the mobile apps by itself. Files a platform can't compile are left out
one by one, each with its reason in the script (Xcode ignores a left-out folder). CI checks that
the project matches the script and builds both apps on every pull request, because a Mac-only API
in a shared folder now breaks them.

### What each platform compiles

| | Mac | iPhone and iPad | Watch |
|---|---|---|---|
| Models, API clients, parsers | ✓ | ✓ | ✓ |
| YouTube view models | ✓ | ✓ | ✓ |
| Sign-in, cookie store, web extensions host | ✓ | ✓ | — |
| YouTube player and its web view | ✓ | ✓ | — |
| Lyrics services | ✓ | ✓ | — |
| Music player, queue, equalizer, scrobbling, AppleScript, App Intents, updater | ✓ | — | — |
| Apple Intelligence (`Services/AI`) | ✓ | — | — |

The mobile apps are YouTube only for now. `YTMusicClient` compiles everywhere (accounts load
through it), but the music player and its screens are the Mac's.

### Stand-ins: the same name, a different file per platform

Shared code keeps calling the names it always called. Where the Mac's type behind a name makes no
sense on another platform, that platform compiles its own file with the same name and only the
members shared code uses. The compiler checks the fit on each platform's build.

| Name | Mac | Mobile |
|------|-----|--------|
| `SettingsManager` | Windows, toolbar, player bars, 60 settings | Watch: `SpectoMobileShared`, language and accent. iPhone and iPad compile the Mac's since 2026-12-13, with their own settings beside it (`SettingsManager+Mobile.swift`) |
| `PackageResourceLookup` | Finds SwiftPM's resource bundle | `Bundle.main` |
| `HapticService` | Force Touch trackpad | Taptic Engine, or the Watch's haptics |
| `YouTubeVideoWindowController` | The separate video window | iPhone and iPad: the full screen player |
| `ScrollForwardingWebView` | Forwards the scroll wheel | Switches the web view's own scrolling off |
| `AirPlayPickerAnchor`, `AirPlayPickerAnchorView` | Positions WebKit's menu | Nothing to do: the system sheet places itself |
| `PlayerBarMarqueeText` | A long title on the player bar scrolls (AppKit) | iPad: one line, cut at its end |
| `YouTubeWatchSurfaceView`, `LoginWebView` | `NSViewRepresentable` | `UIViewRepresentable` |
| `AuthService` | The sign-in state machine | Watch: signed in while it holds a session |
| `WebKitManager` | WebKit's cookie store | Watch: `SessionCookieStore`, a typealias |

This is the cost of not having a module boundary: the contract is whatever shared code uses, not a
written protocol. If the stand-ins multiply or drift, the fix is protocols on the API clients
(`authService`, `webKitManager`) and, later, a real `SpectoCore` module.

### What changed in the Mac's sources

Kept small, and all of it moves or `#if`s:

- `PlayerServiceProtocol`, `YTMusicClientProtocol`, `YouTubeVideoWindowFullscreenPhase` and
  `YouTubeWatchSurfaceAttachment` moved to files of their own, so a platform can take one without
  what it shared a file with. The cookie names and the music origin moved into
  `WebKitManager+AuthMaterial.swift`, the WebKit-free half of the cookie store that the Watch
  compiles too.
- `PlatformImage` and `PlatformView` name `NSImage`/`UIImage` and `NSView`/`UIView`; `ImageCache`
  and the player's web view use them.
- `import YouTubeAskCore` is wrapped in `#if canImport`, because the mobile apps compile that folder
  into their own module. Its `package` declarations need a package name to mean anything there, so
  the project sets `SWIFT_PACKAGE_NAME`. Linking it as a package product instead failed: Xcode names
  a local package after its checkout folder, so `package` access broke in any checkout not named
  `Specto`.
- `#if os(macOS)` around: the window methods of the web extensions host,
  security-scoped bookmarks in `ExtensionsManager`, `AppAppearance.apply()`, the sign-in sheet's
  fixed size. `WebKitManager` allows inline video and Picture in Picture on iOS.

### iPhone and iPad

New SwiftUI for iOS 26.1, on the shared view models: tabs that become a sidebar on iPad, a watch
page, channel, playlist, history and settings.

The tab bar always has Home and Search. Between them are two places the user fills in Settings
(`DockItem`: Subscriptions, Watch Later, Liked Videos, Playlists, History, You; Subscriptions and
Watch Later to begin with). You, with the account, its library and Settings, is the round account
button at the top of every tab, so it does not also take a tab unless asked to. Search stands
apart from the others as a circle of its own: on iOS 27 that is `TabRole.prominent`, as `.search`
alone leaves the tab in the row there unless the system's own search field is used, and that
field showed nothing on iOS 27.2.

`YouTubePlayerService` is the Mac's, unchanged. Its surface locations map onto the phone like this:

| `surfaceLocation` | Mac | iPhone and iPad |
|-------------------|-----|-----------------|
| `.inline` | The watch page | The video's page, which lies over the tabs |
| `.floating` | The video window | The mini player in the tab bar's accessory (`tabViewBottomAccessory`): iPhone, and an iPad window of compact width |
| `.playerBar` | The player bar's video slot | An iPad window of regular width: the slot of the Mac's own player bar, at the window's foot |
| Full view | The video window, full screen | A full screen cover, turned to landscape on iPhone |

An iPad window of regular width has the Mac's YouTube player bar (`YouTubePlayerBar`), and a video
put away goes into its slot. A compact window (Slide Over, a narrow Split View) and every iPhone,
also held sideways, have the mini player: the bar needs about 520 points and Slide Over is 320.
One rule decides both, `YouTubePlayerBarPlace` (2026-12-13), so a video is never put away into a
bar that isn't on screen; when the window's width class changes, a video away from its page moves
along. The Mac's setting for leaving a video is not read for this on iOS.

iOS 26.1 is the minimum because the accessory can only be switched off since then, and that is
how the mini player comes and goes.

#### The video's page and the mini player

The video's page is not pushed onto a tab. It covers the tabs (`AppRouter.watchedVideo`,
`WatchPage`), and there is only ever one: a video opened from it, or the next one in the queue,
takes its place. So putting the page away always shows what was there before the first video,
and never an earlier video. A song gets its own page in the same place (`MusicNowPlayingScreen`):
its cover, square, with the title, time line, buttons and queue; the player's picture is under
the cover and comes out only for an ad or YouTube's cookie question.

Put away, the page's video shrinks into the mini player while the rest of the page fades, and
the tabs show through. The Minimize button and a drag down anywhere on the video do it, whether
the video plays, waits or never loaded; a video that was put away stays in the mini player in any
of those states, until its Close button.

- The page is a full screen cover with a clear background and follows the finger itself
  (`WatchPageDrag`). The system's own ways were tried first: a zoom transition out of the mini
  player gave a full screen cover no drag at all on iOS 27.2, and a sheet draws the page as a
  card whose round corners cut into the video, starts its drag only where nothing else listens
  for touches (over the video that left the buttons), and takes the page off the bottom of the
  screen.
- `MiniPlayerMorph` moves the video from its place on the page to the mini player's picture,
  whose place the mini player reports (`MiniPlayerGeometry`). With no mini player on screen the
  page slides down whole.
- At the end the video's view moves from the page's host to the mini player's in the same step
  that takes the page away. The mini player gives the view the size it had on the page and shrinks
  it as a picture; given its real small size, the web player laid its page out again and the
  picture blinked.

A tap on the mini player runs the same move backwards (`WatchPageDrag(arrives:)`): the page is
up at once, without the system's slide, with its video on the mini player's picture, and grows
from there once its own player has the video. A page opened from a list still slides up.

Whatever plays has two pages, the video's and the music player's, and a button on each leads to
the other (`PlayerPageChoice`). What the viewer starts gets the page of the part of the app they
started it in: the music player's in YouTube Music, whether it is a song or a video from the
history there, and the video's in YouTube. A video picked on another video's page keeps that
page's kind. Both, and what the viewer switched to, hold for whatever the player goes on to by
itself. One page takes
another's place by fading in over it (`AnyTransition.pageOverPage`). Two pages fading across each
other are both half see-through half way, and the tabs under the clear cover showed through.

#### Changing tracks without a wait

A video used to wait for three things in a row: the web player's view and its process, a new
document for every video, and, for the own player, YouTube's answer about a stream.

- The web player is made before anything plays (`MobilePlaybackController.warmUpWebPlayer`): its
  view and process, with no page in it, so YouTube hears nothing of it.
- With a page already loaded, the next video is changed inside it (`changeVideoInPage`, the
  page's own `loadVideoById`), and only a page without a player gets a new document. Inside one
  document nothing tells the old video's late news from the new one's, so the service keeps the
  IDs of the videos being left (`videoIdsBeingLeftInPage`) and ignores what the page still says
  about them.
- A song goes straight to the web player. Next to none has a stream for the own player, and
  asking cost every song a wait.
- The queue's next video follows at once (`queueAdvanceDelay` is zero here). The Mac keeps its
  pause, which gives a page that loads a new document per video time to finish with the old one.

#### Motion

Things move from where they were to where they are; nothing jumps. The pieces are in
`Views/Components/Motion.swift` and `TabSlide.swift`.

- **Tabs slide past each other** (`TabSlide`, `TabSlideDelegate`). A `TabView` only swaps its
  screens. The system has its own way to animate that swap, and it is not used: while such a
  change runs the tab bar takes no taps, so the quick second tap on Search was lost. The swap
  stays instant; a picture of the screen that left and the new screen beside it are moved by an
  animation laid over where they are, so the new screen takes taps from the first frame. The
  delegate stands in front of SwiftUI's own and passes everything else on.
- **An iPad's tabs fade one into the other.** Its tab bar floats in the top row, between the
  screen's own buttons, which are the same on every tab: slid, they crossed the row and passed
  under the bar. The picture of the screen that left fades out over the new one instead, by the
  same delegate. On an iPad the delegate is found from a view beside the tabs
  (`TabSlideFromOutside`), not from inside each tab's screen as on an iPhone: the bar shares its
  row with a screen's buttons only while that screen is a navigation stack and nothing else, and
  the probe's view controller beside the stack sent the buttons to a row of their own.
- **The tab bar takes its new width in a move** (`TabBarMotion.settle`). When the mini player
  comes or goes the bar gets wider or narrower, and by itself it takes the new width in one
  frame, also inside an animation. So the place of every layer of the bar is noted, the change
  is made and laid out at once, and each layer that came out somewhere else is moved there from
  where it was. Reduce Motion leaves the jump.
- **Content arrives** (`View.arrives`): what a page loaded fades in and rises a few points in
  place of standing there at once where the spinner was. The state is the modifier's own, so no
  view changes identity; that matters in a lazy stack.
- **A page pulled down to refresh comes back to where it was** (`RefreshableScrollView`, which
  every page that refreshes uses in place of `ScrollView` and `.refreshable`). When the spinner
  goes, the system slides the page back up, a frame at a time over a third of a second, and it
  drops the slide if the page's height changes meanwhile. Measured on 2026-12-04, the slide
  began and ended within 10 ms, the page left 60 points low under an empty band: a lazy
  stack's height is an estimate from the rows on screen, the spinner going moves the rows, and
  the estimate changed in that same frame (1054 to 1116 points on a page of four rows and an
  empty grid, with nothing loaded in between). A list of rows all alike has no such change and came back. So the content keeps
  the height it had when the pull began until 0.6 s after the refresh is over. Two things
  cancel the task a pull runs in, with the requests in it, and the view avoids both: its own
  state changing (the held height lives in an observed object that only the content's wrapper
  reads) and its owner drawing again (the refresh runs in a task of its own).
- **A press is answered** (`PressableButtonStyle`): cards, rows and symbols give a little under
  the finger and spring back.
- **YouTube and YouTube Music change places as one picture fading into another**
  (`WindowDissolve`): every tab and the bar's own buttons are replaced in one step, so nothing
  could move from an old place to a new one.

A second tap on Search takes the keyboard to its field, so two taps are enough to start typing;
a tap on any tab already on screen leads back to its first page (`AppRouter.select`).

#### Settings

Settings has the account and what holds for the whole app (ad blocking, the language, the Apple
Watch, the version), and a page each for the app's two parts, so it is plain which part a
switch belongs to:

- **YouTube**: Autoplay, Specto's Own Player and Automatic Picture in Picture; what SponsorBlock
  skips in videos; the tab bar's two places.
- **YouTube Music**: whether a song comes up on its page or starts in the mini player
  (`musicOpensPlayer`, off to begin with), and whether the parts of a music video without music
  are skipped (`musicSkipsNonMusicParts`, on to begin with).

The own player and Picture in Picture are not on YouTube Music's page because songs play in the
web player, and its tab bar has nothing to choose: Home, Library and Search.

#### Two players behind one service

The service drives playback through `YouTubeWatchPlaybackControlling`. On the Mac the web player
is the only thing behind that protocol. On the iPhone and iPad `MobilePlaybackController` stands
behind it and picks per video:

- **The web player** (`YouTubeWatchWebView`, the Mac's): the video's page in a web view. It plays
  everything YouTube plays, and it is what most videos use.
- **Specto's own player** (`NativeVideoPlayer`): the video's HLS stream in `AVPlayer`, when
  `YouTubeStreamResolver` finds one. The stream has no ads in it, and the system gives Picture in
  Picture that starts by itself on leaving the app, AirPlay, and captions it draws itself. It
  reports to the service with the same `updatePlaybackState` and `handleVideoEnded` calls the web
  page's script makes, so the queue, autoplay, chapters and the rest don't know which player runs.

The first plan was the other way round: the own player for everything, the web player for the
exceptions. Probing a dozen videos on 2026-12-03 ended that
([API discovery](../api-discovery.md#streams-avplayer-can-open-ios-client-2026-12-02)):

- YouTube's `IOS` client lists an HLS manifest for only some videos. A video uploaded minutes ago,
  one with dubbed audio tracks, music, and most ordinary videos came back without one.
- Those videos do list separate picture and sound files with plain URLs. Writing an HLS playlist
  over them (their `sidx` index gives the byte ranges) played, and then stopped with HTTP 403
  about fifty seconds in: YouTube serves roughly the first ten megabytes of such a file and
  refuses the rest to a player that doesn't hold its attestation token. The `ANDROID_VR` client's
  files behave the same. That code was taken out again.

So the own player is a bonus where the stream exists, a stream that fails twice hands its video
to the web player, and the setting "Specto's Own Player" switches it off altogether. One cost of
the own player: its request is signed out, so what it plays does not reach the account's watch
history.

#### Controls, Picture in Picture, the background

`PlayerOverlay` draws Specto's controls over the video for both players: tap to show, double tap
a side for ten seconds, hold for double speed, swipe up for full screen, a time line with
chapter marks and SponsorBlock's parts; with the controls hidden nothing is drawn over the video,
the time line included. Over the web player the page
never sees a touch, so its own controls never appear; the overlay steps aside only while the page
shows an ad of its own (so Skip can be pressed) or YouTube's cookie question.

- **Picture in Picture**: `AVPictureInPictureController` on the own player's layer; for the web
  player, WebKit's own (`webkitSetPresentationMode` on the page's video element).
- **Background and lock screen**: the own player keeps playing by `AVPlayer`'s background policy.
  The web player is paused by WebKit when the app leaves the screen and `PlaybackSession` starts
  it again a moment later (`WebVideoBackgroundKeeper`), going by what the page says its video is
  doing: the player service hears of that pause too late to go by (`docs/mobile.md`).
- **Now Playing**: `NowPlayingPublisher` for the own player; WebKit publishes its own for the web
  player, so the publisher is off then and a press isn't answered twice.

The surface host (`YouTubeWatchSurfaceView`) is told who holds the video by plain values
(`engine`, `surfaceRevision`), not by reading observable state inside `updateUIView`: when the
player changed from one to the other, a host that only observed did not always take the new view.

#### SponsorBlock, ads, music

- **SponsorBlock is built in** (`SponsorBlockClient`, `SponsorBlockController`). It works on the
  position the service reports, so it skips in either player. It asks sponsor.ajay.app by the
  first four characters of the video ID's SHA-256, so the server doesn't learn which video is
  watched. The Mac keeps using the add-on. What is skipped depends on what plays: in a video the
  kinds chosen on YouTube's settings page, in a song only the parts without music, by YouTube
  Music's own switch. Before, a song was skipped by the kinds chosen for videos.
- **Ads**: the own player's stream has none. For the web player the Mac's add-on installer
  (`AddonInstaller`, `ExtensionsManager`, the permission review) compiles for iOS and Settings
  offers uBlock Origin Lite, the project's own Safari build, unchanged. At first it loaded
  and did nothing, with no error anywhere. Three causes, found by tracing what it does to the
  page (`-SpectoTraceAdBlocking`, `docs/mobile.md`):
  - A signed-out viewer's player runs in a store that keeps nothing, which WebKit counts as
    private browsing and keeps extensions out of. Every loaded extension now has
    `hasAccessToPrivateData` (ADR-0014).
  - uBlock reloads all its network rules the first time a window gains focus, and until WebKit
    has taken them in again none are in force. The window used to appear with the first player,
    so the first video ran without them. It now appears when extensions load (ADR-0014).
  - Unrelated to uBlock, and what a signed-in viewer would have hit: in some sessions YouTube's
    page starts with a script that sends an iPad-like device to m.youtube.com, and the player
    stayed black. The watch address now carries `app=desktop`.
  Rebuilding uBlock for the app was not needed and would have meant shipping its GPL code.
  The add-on updates itself from its project's releases (ADR-0045), since an ad blocker with
  old lists stops blocking.
  - On the real iPhone the install then failed with "The download couldn't be unpacked": the
    unpacker compared each file's path with the folder's after `standardizedFileURL`, which
    drops a leading /private only from paths that exist. An iPhone's temporary folder is under
    /private/var, so no file about to be written ever matched its own folder. The Mac and the
    simulators have no such path; a test now unpacks under /private.
  - Nobody finds an add-on in Settings before the first ad. The app offers it once at first
    launch and with a Block Ads button on an ad (`AdBlockingOffer`); nothing is downloaded
    before the user says so. The offer's sheet is as tall as what it says: half a screen is
    half of a small card on an iPad, where the note under the add-on's name was cut off.
  - **Rule files WebKit never finished are removed at launch** (`UnfinishedRuleListFiles`,
    shared with the Mac). WebKit builds uBlock's network rules into a file of about 117 MB,
    under a temporary name until it is done, and an app closed meanwhile leaves the unfinished
    file behind for good. WebKit built that file afresh at every launch, three times over
    (measured 2026-12-04), so there were minutes after every launch in which closing the app
    left up to 117 MB. A simulator restarted by tests held fifty such files, 3.3 GB; the Mac's
    debug containers held a few. Files of that name left untouched for an hour are removed
    when the app starts. An hour, because a second copy of a Mac app may be building one now.
  - **The add-on has an address under Safari's scheme** (`WebExtensionAddress`, shared with
    the Mac; ADR-0014 has the measurements). Until the code came together it was one that
    stayed; since 2026-12-13 it is the Mac's, new at every launch. Left to itself, WebKit gives
    it a `webkit-extension://` address at every launch. uBlock Origin Lite knows WebKit by Safari's
    scheme, took the app for Chrome, and added strict blocking rules for the session at every
    launch, which WebKit cannot run and which made it build the rule file three times per
    launch, six minutes in a simulator, with no network rule in force until the first build was
    done. Under `safari-web-extension://` a launch builds nothing and the rules are there from
    the start: measured with the address that stayed on the iPhone, and with the one new at
    every launch on the Mac.
- **YouTube Music**: a switch at the top of every first-level screen swaps the tabs for Home,
  Library and Search of YouTube Music (`Sources/SpectoMobile/Music`), on `YTMusicClient`. A song
  is a YouTube video, so it plays in the same player and the songs after it go into the player's
  queue; it starts in the mini player, or on its page if Settings says so.

#### What the Mac's web player needed before it would play on an iPhone

Each found by running it:

- **`playsinline`.** An iPhone plays a video inside the page only if its element carries that
  attribute, whatever `allowsInlineMediaPlayback` says, and YouTube's desktop page doesn't set it.
  WebKit took the video into the system's full screen player and paused it after a second.
  `YouTubeWatchWebView.inlinePlaybackScript` marks every `<video>` before it can start.
- **Desktop mode instead of a user agent string.** The Mac sets a Safari user agent on its web
  views. On an iPhone that left `navigator.platform` saying "iPhone" under a Macintosh user agent,
  and YouTube stopped the stream about a minute in with `ump.spsrejectfailure`: its proof of a
  genuine browser was refused. `WebKitManager.applyDesktopClassBrowsing` uses WebKit's own desktop
  content mode, which is what Safari on iPad does and changes the user agent and the platform
  together; with it the same video played through. **A web view on iPhone or iPad must not set
  `customUserAgent`.**
- **YouTube's cookie question.** Signed out in Europe, YouTube lays "Before you continue to
  YouTube" over the page and pauses the player until it is answered. `CookieChoice` notices the
  wait, says so over the video, and on request shows the page whole so the viewer answers YouTube
  themselves. Specto never answers for them. A signed-out viewer is asked again after every
  launch, because signed-out playback uses a data store that keeps no cookies.

### Apple Watch

The Watch signs in through the iPhone. `WatchLink` (iPhone) sends the Google session cookies for
`youtube.com` and `google.com`, the selected brand account and the language as WatchConnectivity's
application context, and sends them again when they change. `PhoneLink` (Watch) hands them to
`SessionCookieStore`, which keeps them in a file that is encrypted at rest, unreadable until the
Watch's first unlock, and left out of backups: the same choice as the Mac's `cookies.dat`
([ADR-0058](0058-secrets-in-the-app-container.md)).

From there the Watch runs the shared `YouTubeClient` and view models itself, over its own network
connection. It does not go through the iPhone for data, so its lists load with the iPhone out of
reach.

The Watch plays sound by itself, with `AVPlayer`. It has no web view, so it can't use the
player the other apps share. `YouTubeStreamResolver` asks YouTube's `player` endpoint as the
`IOS` client, whose answer carries an HLS manifest that `AVPlayer` opens as it is, with no
signature to work out ([API discovery](../api-discovery.md#streams-avplayer-can-open-ios-client-2026-12-02)).
`WatchPlayer` plays the manifest's sound-only playlist, so no picture is downloaded, and the
system's Now Playing screen is its controls. Three limits follow. YouTube lists that manifest for
only some videos (found on 2026-12-03, see the iPhone section above), so most videos don't play
on the Watch at all yet, and it has no web view to fall back on. And because the request is signed
out, a video that needs an account doesn't play there, and what does play isn't added to watch
history. For those, and for the picture, a video also offers **Play on iPhone** (a message
to the iPhone app, which iOS launches in the background when it isn't running; see
[docs/mobile.md](../mobile.md)).

Search and playback work on a Watch that has no session; the account's lists appear once the
iPhone has sent one.

### Build, identity and signing

- `Config/Mobile.xcconfig`: bundle ID `com.czubaker.Specto` (Watch: `.watchkitapp`), iOS 26.1,
  watchOS 26.0, and the mobile apps' own version line, starting at 0.1.0.
- A real iPhone or Watch needs an Apple developer team: `DEVELOPMENT_TEAM` in
  `Config/Local.xcconfig`, which git ignores.
- `Scripts/build-mobile.sh` builds both apps for the simulator without signing.
- Strings come from the Mac's `Localizable.xcstrings`, which Xcode compiles; the `.lproj` mirrors
  stay out of the mobile targets. New mobile strings go into the same catalog, in every language.
- `SpectoLink`, a SwiftPM target over `Sources/SpectoMobileShared/Link`, exists so the link's tests
  run with the Mac's unit tests.

## Consequences

- A fix to a parser, an API call or the player reaches all three apps.
- A change to the Mac app in a shared folder can break the mobile apps. CI builds them on every
  pull request, on the runner the unit tests already use (ADR-0065).
- Adding or removing a shared loose file means editing the script and regenerating the project.
- The Watch holds a copy of the Google session. Signing out on the iPhone removes it at the next
  contact, not instantly.
- The mobile apps can't be released the way the Mac app is. Without a paid developer account they
  install from Xcode with a personal team and expire after a week; the App Store would not accept a
  client like this one.

## What has been checked

In the simulators (iPhone 18 Pro and iPad Pro 11-inch on iOS 27.2, Apple Watch Series 12 on
watchOS 27.2), signed out, on 2026-12-02 and 2026-12-03:

- Home's public shelves, the watch page with chapters and comments, the sign-in prompts, Settings.
- **The web player** under Specto's controls on the iPhone: playing, the controls, the Ad mark
  while YouTube shows an ad, YouTube's cookie question from notice to answer to playback.
- **The own player** on the iPhone and iPad: a video with a manifest playing past two and a half
  minutes, the controls, captions and quality being offered.
- **Picture in Picture**, own player, on the iPad simulator: asked for, started, the video floating
  over the app. (The iPhone simulator has no Picture in Picture.)
- **Background and lock screen**, both players, on the iPhone simulator with sound at 1%: the
  position kept advancing for half a minute after Home and after Lock. A muted video does stop
  after about fifteen seconds in the background; iOS does not count it as sound.
- **SponsorBlock**: marked parts fetched and drawn on the time line.
- **The ad blocker add-on**: installed from its release, its access reviewed, turned on, loaded
  (also after a relaunch).
- **The ad blocker blocking** (2026-12-03, iPhone simulator, web player, signed out): six
  popular music videos, each played for 55 seconds with uBlock Origin Lite turned off and again
  with it on. Off: the player's answer listed ads and an ad played in all six. On: uBlock's
  script guarded the answer, it listed no ads, and no ad played in any of the six; the videos
  started at once. In the store a signed-in viewer's player uses (`-SpectoPersistentStore`,
  still signed out) three videos played 37 to 60 seconds the same way, with uBlock on only.
  Requests to an ad server were refused from a page's first request once uBlock's rules had
  loaded, about a minute after launch in the simulator.
- **The interface of 2026-12-03** (iPhone simulator, recorded and read frame by frame where it
  moves): the video's page put away by a drag on the video and by its button, the video landing
  in the mini player with no blank frame; the same for a song's page; a video from Up Next
  taking the page's place and Minimize leading back to Home; a channel page opened from the
  video; a channel's Videos sorted by Popular; the tab bar with its two chosen places; the You
  page from the account button; Home back in place after a pull to refresh. That last check
  missed the fault: signed out the refresh was over before the finger was lifted. It was found
  again on the iPhone the next day, and is described under Motion.
- **On the real iPhone** (reported by the user, 2026-12-03): the add-on installs and its review
  opens.
- **On the real iPhone, signed in** (reported by the user, 2026-12-04): the session is there
  after the app was closed and opened again, Home has its whole feed then, and a page is back
  in place after a pull to refresh.
- **A slow start stays paused.** Several runs in a busy simulator took more than fifteen seconds
  to start a video; the player service then gives up, as it does on the Mac, and the video
  waits, paused, for Play.
- **YouTube Music**: Home's shelves, a playlist page, a song starting in the mini player.
- **Motion and Settings, 2026-12-03** (iPhone simulator, music and YouTube, recorded and read
  frame by frame): the page growing out of the mini player; a song's page and a video's page
  changing places; the next song's page fading in over the last with nothing showing through;
  tabs sliding both ways and a second tap on Search bringing up the keyboard; the tab bar
  stretching under the arriving mini player and shrinking back; YouTube and YouTube Music
  dissolving into each other; a feed fading in once loaded; SponsorBlock's kinds coming in
  under their switch. Settings' three pages; a song opening its page with the switch on and
  starting in the mini player with it off; a tap on the open tab leading back to its first page.
  SwiftUI's "Invalid frame dimension" fault, logged once per arrival of the mini player until
  then, no longer appears: the mini player had less room than its buttons need while the bar
  brought it in, and laid its picture out in less than nothing.
- **The evening of 2026-12-03** (iPhone 18 Pro and iPad Pro 11-inch simulators, signed out):
  - SponsorBlock skipping: a song with a marked start jumped from 0 to 36 s; with Skip
    Non-Music Parts off the same song played 85 s with no jump and nothing fetched. Seen on
    two clips.
  - A press on a card, a row and a symbol, frame by frame; a song after a video in the own
    player; a song's page changed while YouTube's cookie question was up.
  - The own player no longer takes the sound on the main thread: iOS logged "AVAudioSession
    Hang Risk" at every start and does not since.
  - A song's page shows no time left until the song's length is known (it said −0:00).
  - **iPad**: the tabs in the bar at the top, five music cards or three video cards to a row,
    the You page, Settings and its two pages, a video's page with the own player, the mini
    player, a song's page, the ad blocker offer with its note in full, the tabs fading into
    each other with the bar and the buttons standing still.
  - iPhone again after the iPad's changes: tabs sliding both ways, the offer's sheet as tall
    as what it says.
  - The unfinished rule files: 44 removed at one launch, 3058 MB, uBlock loading as before.
  - The add-on's address (2026-12-04): three builds of the rule file per launch before; with
    the address, two at the first launch and none at the two after it, the add-on's background
    page up four seconds after launch. Eight seconds after a video's page had loaded, a
    request to a blocked tracker failed, one to YouTube went through, and an image under a
    redirect rule came back as the add-on's own file.
- The Watch app's menu, search and its audio player starting a stream (2026-12-02).

Not checked, and to be treated as unproven:

- **Most of what needs an account.** The user signed in on the iPhone and reported the session
  after a relaunch and Home's feed (above). Not known: like, subscribe, Watch Later, comments,
  the music library, switching accounts, and anything signed in on an iPad or a Watch.
- **Real devices.** Sound, the Now Playing card and its buttons, AirPlay, rotation by turning the
  phone.
- **Picture in Picture in the web player.** It needs a device that has both Picture in Picture
  and a web player that plays: the iPhone simulator lacks the first, and in the iPad simulator the
  page's video never got past its first frame (the own player played there).
- **Picture in Picture starting by itself** on leaving the app (own player): the system reported
  it armed; nobody left the app to see it.
- **Add to Playlist, and Watch Later and Liked Videos as tabs**: they need an account.
- **The ad-blocking offer** end to end: its button on an ad and the sheet were seen, the
  install from the sheet was not run.
- **The ad blocker with an account**, on ads in the middle of a long video, and over days:
  YouTube changes how it serves ads, and uBlock answers with new lists, which arrive with the
  add-on's next release (it updates itself, ADR-0045). No update is on record as having
  arrived that way on a device.
- **The two extension changes** (ADR-0014): since the two apps' code came together
  (2026-12-13) they are for iPhone and iPad only, and the Mac keeps its behaviour.
- **The iPhone–Watch link**, and sound on a real Watch.
- **iPad** with its sidebar open, turned on its side, or in a narrow window. The tab bar's move
  under the mini player is iPhone only.
- **A change inside the page during an ad.**
- **Block Ads pressed in full screen.** The offer's sheet hangs on the views that also present
  the full-screen player, and a view that is presenting does not present a second thing. A
  review of the code (2026-12-04) expects the press to do nothing there; nobody has tried it.
- **YouTube Music's Home loading further shelves** at its end: signed out, YouTube Music
  answers with none, so the paging has only run to that answer.
- **The Mac's add-on address on iPhone and iPad**: since 2026-12-13 they take the Mac's
  address, new at every launch, in place of the one that stayed (ADR-0014). Its unit tests ran;
  no device has started with it. The Watch app was built, not run, after the settings change
  it shares.


On real devices, beyond the simulators:

- **Apple Watch** (2026-12-12): the Watch app installed on the Watch and started, once its
  provisioning profile listed the Watch (`Scripts/install-device.sh` sees to it, docs/mobile.md).
  Nothing in it was used.
- **iPad Air 3** (iPad11,3, iPadOS 26.7.3, Touch ID, 2026-12-13, over the cable): installed and
  started, signed out. Its log shows the web player made, uBlock Origin Lite loaded and Home
  asked for its signed-out shelves. Nothing was played and nothing on its screen was seen by
  whoever wrote this.
- **iPad Air 3, the Mac's player bar** (2026-12-13, over Wi-Fi, signed out, muted, held on its
  side): a video opened, put away with the Minimize button's path, paused and played from the
  bar, and taken back to its page (`-SpectoPutAway`, `-SpectoPlayPause`, `-SpectoReturnToPage`),
  once in Specto's own player and once in the web player. In both the video played on in the
  bar's slot and back on its page, with its time running, and the bar showed no Volume,
  AirPlay, Picture in Picture or Float on Top. Not tried: a narrow window (Split View, Slide
  Over), where the mini player should take over, and the bar held upright.

## Next

1. Sign in on a real iPhone and work through the unchecked list above, Picture in Picture in the
   web player first.
2. Watch the ad blocker signed in and on a long video with ads in the middle; check the Mac
   app signed out with an add-on.
3. A stream for every video. It needs what YouTube's own clients have: an attestation token
   (the web page makes one for itself) or the `n` and signature transforms of the page's player.
   Until then the Watch plays only what has a manifest.
4. Watch history for the own player: its `playbackTracking` URLs, called with the account's
   session. That changes account data, so it waits for the user's go-ahead and a signed-in test.
5. Lyrics, Ask Gemini, live chat and notifications: the view models are shared and only need
   screens.
6. A test target for the mobile apps' own code, and UI tests on the simulator.
