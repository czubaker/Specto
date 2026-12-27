# iPhone, iPad and Apple Watch

Specto's mobile apps live in this repository and share the Mac app's data layer and YouTube
player. [ADR-0078](adr/0078-iphone-ipad-and-apple-watch.md) explains why they are built the way
they are; this page is how to work on them.

> The mobile apps are at their first milestone. The iPhone app runs on its maintainer's iPhone,
> signed in. The iPad app has started on a real iPad Air 3 (iPadOS 26.7, 2026-12-13), signed
> out, and the Watch app on a real Watch (2026-12-12); beyond starting, both have run only in the
> simulators, signed out. The ADR lists what has been checked.

## Layout

| Folder | What is in it |
|--------|---------------|
| `Sources/Specto` | The Mac app. The mobile apps compile its `Models`, `Services/API`, `Services/Auth`, `Services/WebKit`, `Services/Lyrics`, `Services/Library` (the Guest's library, which the API clients answer from), `ViewModels/YouTube`, `Utilities` and the YouTube player, apart from the files left out in the script below |
| `Sources/SpectoMobile` | The iPhone and iPad app: `App` (entry point, services, router), `Views`, `Player` (what the shared player needs around it), `Services` (the link to the Watch), `iPad` (what the Mac's views need on an iPad) |
| `Sources/SpectoWatch` | The Watch app: `Views`, `Session` (the link to the iPhone, services), `Platform` (its `AuthService` and cookie store) |
| `Sources/SpectoMobileShared` | Both: `Platform` (their `HapticService` and `PackageResourceLookup`, and the Watch's `SettingsManager`), `Link` (what the two apps send each other), `Views` |
| `SpectoMobile.xcodeproj` | The Xcode project, **generated**; don't edit it by hand |
| `Config/Mobile.xcconfig` | Bundle ID, deployment targets, version |

## Build

```bash
Scripts/build-mobile.sh                # the iPhone and iPad app, with the Watch app inside it
Scripts/build-mobile.sh SpectoWatch    # the Watch app alone
```

Both build for the simulator, without signing, and need no simulator runtime installed. This is
the check CI runs on every pull request. A change is done when it passes for the platforms the
change touches, on top of the Mac's `swift build`, tests, SwiftLint and SwiftFormat.

To run in a simulator, install the iOS and watchOS runtimes (Xcode → Settings → Components), open
`SpectoMobile.xcodeproj` and run the `SpectoMobile` scheme. The app honors the same UI-test launch
arguments as the Mac app (`UITestConfig`), which swap in mock API clients.

From the command line, after `Scripts/build-mobile.sh`:

```bash
xcrun simctl install booted .build/xcode-mobile/Build/Products/Debug-iphonesimulator/Specto.app
xcrun simctl launch booted com.czubaker.Specto -SpectoMuted YES
```

Debug builds take a few launch arguments for test runs:

| Argument | App | What it does |
|----------|-----|--------------|
| `-SpectoMuted YES` | both | Plays without sound: a simulator plays through the Mac's speakers |
| `-SpectoOpenSearch "<query>"` | Watch | Starts on Search with the query's results |
| `-SpectoOpenVideo <videoId>` | Watch | Starts on that video's page |
| `-SpectoAutoplay YES` | Watch | With `-SpectoOpenVideo`, presses Play |
| `-SpectoAskPhone YES` | Watch | Asks the iPhone for its session at launch, as Try Again does, even when the iPhone seems out of reach, so that one of the two answers always comes. The log says "The iPhone answered the request for its session" or "The iPhone did not answer: …" |

The Watch has the last four because a script can't tap a Watch.

A simulator signs in like a device does: with your own Google account, in the app's sign-in sheet.
Signed out, Home shows YouTube's public shelves, Search works, and videos and songs play: a
signed-out player carries the answer "Reject all" to YouTube's cookie question, as on the Mac
(`PlaybackConsentCookie`).

To run on your iPhone and Watch, put your Apple developer team in `Config/Local.xcconfig` (git
ignores it):

```
DEVELOPMENT_TEAM = ABCDE12345
// A team other than the maintainer's also needs its own bundle ID:
// SPECTO_BUNDLE_ID = com.example.Specto
```

Then `Scripts/install-device.sh` builds the Release configuration for the device
(`CONFIGURATION=Debug` in front of it: the Debug one, which the launch arguments and Safari's
inspector need), signs automatically and installs on the first paired iPhone or iPad (or the one
you name). A device that was paired with this Mac once,
by cable, is afterwards reached over the local network too, so later installs need no cable: the
phone only has to be awake and on the same network. The first time, the iPhone refuses to open
the app until you trust the developer under Settings → General → VPN & Device Management.

The Apple Watch app goes to the Watch with the iPhone app, and the Watch refuses it unless the
Watch app's provisioning profile lists the Watch: "Unable to install Specto. This app cannot be
installed because its integrity could not be verified" (2026-12-12). Xcode registers only the
device it builds for, the iPhone, so the profile listed the phone alone. When the paired Watch is
missing from it, `Scripts/install-device.sh` builds the Watch app for the Watch once (which
registers the Watch with the team), sets aside the Watch app's profiles that leave the Watch out
and signs again. The Watch must be paired with this Mac (Xcode → Devices and Simulators) and
have Developer Mode on. `xcrun devicectl device install app` installs the Watch app straight on
the Watch too, from `Specto.app/Watch/SpectoWatch.app`.

To see what the app did on a device, have a Debug build write a trace to
`NSTemporaryDirectory()` ([the template](common-bug-patterns.md)) and copy the file off, with
your own bundle ID if `Config/Local.xcconfig` sets one. The device need not be unlocked, and the
app need not be running:

```bash
xcrun devicectl device copy from --device <udid> \
  --domain-type appDataContainer --domain-identifier com.czubaker.Specto \
  --source tmp/specto_trace.log --destination trace.log
```

To read the app's log as it runs, launch it from the Mac with its console attached. The device
must be unlocked, and `--` goes before the bundle ID, or the app's own arguments are read as
`devicectl`'s:

```bash
xcrun devicectl device process launch --device <udid> --terminate-existing --console \
  --environment-variables '{"OS_ACTIVITY_DT_MODE": "enable"}' -- com.czubaker.Specto -SpectoMuted YES
```

Stopping that command (Control-C, or killing it) ends the app too: `devicectl` sends it SIGTERM.
The app then looks as if it had quit by itself, with no crash report (an iPad run on 2026-12-13
was this). To leave the app running, launch it again without `--console`.

Nor does what `devicectl` says at the end tell a crash from a quit: a Watch app that stopped on
a trap (`EXC_BREAKPOINT`) was reported as "The app terminated with the exit code 0" (2026-12-13).
Look for a crash report instead, and copy it at once: that one had left the Watch's folder two
minutes later.

```bash
xcrun devicectl device info files --device <udid> --domain-type systemCrashLogs
xcrun devicectl device copy from --device <udid> --domain-type systemCrashLogs \
  --source <name>.ips --destination crash.ips
```

With a free ("Personal Team") Apple account the app runs for seven days and then refuses to
open until it is installed again. The seven days are the provisioning profile's, counted from
the moment Apple made it, and Xcode goes on signing with a profile it has for as long as that
one is valid: installing again on the fifth day leaves the app two days, not seven (checked on
2026-12-10: an install four hours after a profile was made carried that profile, and the next
one, with Xcode's copy set aside, a profile made that minute). `Scripts/install-device.sh
--renew` moves Xcode's copies of the app's profiles out of
`~/Library/Developer/Xcode/UserData/Provisioning Profiles` before it builds, which makes Xcode
ask Apple for new ones, and puts them back if the build fails; profiles of other apps are left
alone. It ends by saying until when the install is signed, and fails if the profile it got is
not a new one. Either way the app's data is kept. A paid developer account makes it a year, and
is what TestFlight needs for installs that arrive anywhere without this Mac.

## Releases

The mobile apps are published from a repository of their own,
[czubaker/Specto-iOS](https://github.com/czubaker/Specto-iOS): this tree, with a README about
the mobile apps in place of the Mac's. Its `main` is this line of work; the Mac app's repository
and its release tags are not pushed there.

A release is a tag `v<MARKETING_VERSION>` (from `Config/Mobile.xcconfig`) with one file:

```bash
Scripts/package-ipa.sh    # .build/ipa/Specto-<version>.ipa
```

The script builds the Release configuration for a real device with signing switched off and
packs the app, with the Watch app inside it, as an `.ipa`. It is not signed, so whoever installs
it signs it with their own Apple account. The team in `Config/Local.xcconfig` is left out of
the build, so nothing of the maintainer's Apple account is in the file. Before publishing one,
look inside it all the same: no `embedded.mobileprovision`, no `_CodeSignature`, and no team ID
in `Info.plist`.

The Release configuration, which `Scripts/install-device.sh` installs too, leaves out everything under `#if DEBUG`: the launch arguments above
(`-SpectoMuted` among them, so a simulator running it plays aloud) and the web views being open
to Safari's inspector.

## Changing what the mobile apps compile

`Scripts/generate-mobile-project.py` is the list. After changing it:

```bash
python3 Scripts/generate-mobile-project.py           # rewrite the project
python3 Scripts/generate-mobile-project.py --check   # what CI runs
```

- **A new file in a shared folder** joins the mobile apps without any change. If it uses a
  Mac-only API, either keep that part behind `#if os(macOS)` or add the file to the folder's
  `leave_out` list, with the reason as a comment.
- **A file from a folder the mobile apps don't take whole** (most of `Services` and `Views`) goes
  in `LOOSE`.
- **New mobile-only code** goes under `Sources/SpectoMobile`, `Sources/SpectoWatch` or
  `Sources/SpectoMobileShared`; those folders are synchronized, so there is nothing to register.

## Stand-ins

Shared code calls `SettingsManager.shared`, `HapticService.toggle()`, `WebKitManager` and a few
other names on every platform. On a platform where the Mac's type makes no sense, a file of the
same name supplies the members shared code uses (the table is in the ADR). When shared code starts
using a member a stand-in lacks, that platform's build fails with "has no member": add it to the
stand-in.

Don't reach for a stand-in to share *behaviour*. If the Mac's logic should run on the phone too,
make the Mac's file compile there.

`SettingsManager` went that way when the iPad began to take the Mac's views (2026-12-13): the
iPhone and iPad app compiles the Mac's `Services/SettingsManager.swift`, so a Mac view reads and
changes its settings with the Mac's keys, defaults and migrations. Where the phone must differ, the
Mac's file says so behind `#if os(iOS)`: a video left while it plays goes to the mini player, the
Lighter Video Player stays off, and the switches the phone reads (romanization, autoplay) are read
as launch arguments too. The settings only the phone has (its own player, SponsorBlock, the tab
bar's places, Home's parts, music or YouTube) are `MobileSettings`, handed on as properties of
`SettingsManager` by `App/SettingsManager+Mobile.swift`, so screens keep reading
`settings.usesOwnPlayer`. A switch there is read with `SettingsManager.isOn`, which takes a launch
argument's text. The Watch keeps a small `SettingsManager` of its own
(`SpectoMobileShared/Platform/SettingsManager.swift`): the content language and the accent.

## The Mac's player bar on iPad

An iPad window of regular width shows the Mac's YouTube player bar at its foot
(`iPad/IPadPlayerBar.swift`), compiled from the Mac's own files (`YouTubePlayerBar` and the
`PlayerBar*` views it is built of, listed in the script). A put-away video plays in the bar's
slot instead of the mini player, and the bar's slot sits under the video's page while it plays,
so the page's video has a place to shrink into. A compact window and the iPhone keep the mini
player. `YouTubePlayerBarPlace` is the rule for both, and its tests run with the Mac's.

The video's page keeps the bar at its foot, as the Mac's main window does. The page is a
full-screen cover over the tabs, and over their bar, so it has a bar of its own in the same place
(`iPadPlayerBar(isShown:onWatchPage:)`): the same player's, not a second player. The video stays on
its page, so the bar's slot shows the thumbnail, and only the window's bar ever holds the video
(`PlayerBarSlotPicture`): it goes there as the page goes away. With the bar under it, the video
leaves out the controls the bar has (`PlayerOverlay`'s `controlsOnBar`,
`IPadPlayerBarCoverage`): play, previous and next, the time and scrubber, Full view, AirPlay,
Picture in Picture, captions, and the gear's choices the bar has. What the bar doesn't show stays
over the video, and full screen, a compact window and the iPhone keep every control. The
Minimize button, a swipe down and the taps on the video stay too.

The page's own buttons do the same (`PlayerBarPlace.shows`): Like, Dislike, Share, Watch Later,
Add to Playlist and Subscribe leave the page while the bar has them and plays the page's video,
and come back as the bar loses them, whether the user takes them off it or the window narrows out
of the bar. Lyrics and the music player's page stay, since the bar has neither. A compact window
and the iPhone keep every button.

Its items are the Mac's, with the iPad's own where the Mac's need a window or a pointer:

- **Share** opens the system share sheet (`ShareLink`) where the Mac opens its share picker. It
  is on the iPad's standard bar, after Watch Later, where the Mac's leaves it to Customize. A bar
  saved before then gets it once, at that place, and keeps it off if the user takes it off again
  (`SettingsManager.addShareToSavedPlayerBarOnce`).
- **AirPlay** opens what the button over the video opens: WebKit's picker for the web player,
  the system's route button, under the bar's icon, for the own player. The gear can't hold it.
- **Picture in Picture** is the system's, in whichever player plays the video
  (`MobilePlaybackController`); on the Mac the item pops the video out into a window.
- **Save to Playlist**, **Sleep Timer** and the gear menu, with the items placed in it, are the
  Mac's menus. iPadOS grows a menu out of the glass its button sits in, so the bar's glass is a
  background behind its items on iPad: inside it, the gear's menu took the whole bar with it.
  The iPad's bar has no glass container (`IPadPlayerBarGlassContainer`): one draws that
  background glass over the items, and the bar showed as an empty capsule (seen on the iPad,
  2026-12-13).
- **Queue** shows the Mac's queue panel at the window's trailing edge, above the bar.
- **Customize Player Bar…**, in the gear menu or the bar's own menu (a long press), opens the Mac's sheet (page sized, scrolling when
  the iPad is held upright). It has two of the Mac's three pages: Player Bar, the YouTube bar's,
  and Tabs, which turns the wide window's tabs on and off and orders them (below), for the
  source on screen. The video page doesn't follow the Watch Page's settings yet, so that page
  stays the Mac's. Tabs shows the Mac's preview of the toolbar's tab bar (`ToolbarTabBar`,
  compiled for iOS for it); the list's rows have a switch and move by edit mode's handles.

The bar leaves out **Volume** and **Volume Slider** (the iPad's own buttons set the volume) and
**Float on Top** (a Mac window level): the sheet doesn't offer them, and dims them where they're
placed (`YouTubePlayerBar.leftOutOnIPad`). The storyboard frame over the timeline is the Mac's
alone: it is cut with AppKit.

Long titles don't scroll (`PlayerBarMarqueeText` is a stand-in that cuts the line), and the
loading highlight rests in the middle of the bar, as the Mac's does with Reduce Motion.

### The Mac's tabs and toolbar items

The same window has the Mac's tabs (`iPad/IPadWindowToolbar.swift`): the ones the Mac's toolbar
shows for YouTube or YouTube Music, in its order, from the same settings (`youtubeTabs`,
`musicTabs`; standard for YouTube: Home, Subscriptions, Watch Later, History, Playlists, Shorts).
They are picked with the Mac's own tab bar (`ToolbarTabBar`) in the middle of every page's bar, in
place of the system's tab bar, which a wide window hides. It is as tall as the round buttons beside
it (44 points, with 15-point titles) and has their glass. It is as wide as the Mac lets it be: the
window less the wider of the bar's two ends, on both sides. Tabs that don't fit go into its More
menu. A compact window and the iPhone keep the system's tab bar and the iPad's own tabs: Home, the
two places Settings fills, and Search.

A tab the tab bar shows doesn't name its first page again in large type, as the Mac's pages don't:
the bar already says where the window is (`IPadWindowTabs.leavesTitleToBar`). The page keeps its
title, shown inline, where the tab bar stands in for it, so the Back button's menu, VoiceOver and
the app switcher still read it. (`toolbar(removing: .title)` takes the tab bar away instead, as it
holds the title's place.) The first page pushed on such a tab asks for the large title it had over
it before (`IPadPushedPageTitle`), since a page that doesn't say otherwise takes the page under
it's way. A page that asks for an inline title of its own keeps it, and every deeper page is as it
was. A first page that asks for an inline title itself (Watch Later, Shorts, most of YouTube
Music's) had no large title to leave, so the page pushed on it is as it was too
(`IPadWindowTabScreen.asksForInlineTitle`). A tab only the account menu opens, and every page of a
compact window, keep their large titles. A tab under the bar's More menu leaves its title too, as on
the Mac: UIKit doesn't draw a large title asked for while its page is on screen (turned to portrait,
the iPad put History under More and asked for its title, and none came), so the rule can't follow the
window's width. Both pages always ask for a mode, never none, so a tab moved into or out of the bar
doesn't make the page anew: with none, UIKit is told "always" for a stack's first page and
"automatic" for a pushed one, so those are what they ask for when the rule doesn't apply.

The video's page has the same top bar, as the Mac's toolbar stays over its video page
(`iPadWatchPageTopBar`). The page is a cover over the tabs, whose own bar is under it in the same
place, so the bar stands still while the page comes and goes: in a wide window the page fades in
under it rather than sliding up from below, and on its way into the player bar the page's bar fades
with the page. A tab picked there puts the page away into the player bar and opens the tab, the tab
under the page at its first page, as the Mac's tab bar takes its video page away
(`IPadWindowTabs.select`); Search opens Search, and the account menu's Switch Account and Sign Out
wait until the page is gone (`AppRouter.putAwayWatchPage`). The stack that carries the bar is on
every iPad, with the bar hidden in a compact window, so a window changing width never makes it anew.

In a wide window the page itself is the Mac's (`WatchScreen.theater`), YouTube's theater page: one
page that scrolls, the video across the whole width at the top with square corners, and under it the
title, channel, description and comments beside the queue and Up Next, in the Mac's 360-point column,
which goes under the details where the Mac's would (less than 400 points for them). It is the same
in both orientations, so turning the iPad only resizes it. The video is measured where the page has
scrolled it, and goes into the player bar from there; a drag down on it puts the page away from the
page's top, and scrolls further down. A window that crosses the width of the player bar (Split View,
Stage Manager) gives the page the other layout, which hosts the video anew: the player's own view
and its place in the video carry over, as when the video goes into the mini player.

Every page of the window, pushed ones too, ends its bar with the Mac's trailing items: the
bell (YouTube with an account), Search (as the Mac's: it opens Search with the keyboard up, as ⌘F
does on the Mac, shows Search again over a page opened from it, and on Search goes back to the tab
it covered), a round button to the other source (the Mac's
`ToolbarSourceButton`: ♪ on the YouTube side, ▶ on the YouTube Music side) and the account
picture. They are one toolbar item, 8 points apart as the Mac's toolbar sets its buttons
(`IPadWindowTrailingButtons`), and the tabs keep the toolbar's 20 points clear of them at any
width: as four items the toolbar set them 20 points apart, as far as from the tabs, and the two
ends read as one row. The pages' own switch, bell and picture step aside there. One inbox
serves every page's bell, and one task polls it for the window (`IPadNotificationsInbox`).

With a personal account the picture opens the Mac's account menu (`AccountMenuContent`, in
`iPad/IPadAccountMenu.swift`): the account and Switch Account (brand accounts, switched as
Settings switches them), Sign Out (as Settings: at once, with an alert if the saved sign-in
couldn't be removed), Settings…, the tabs the bar hides, Tabs in Bar with Customize Tabs…,
Appearance, Refresh and Customize Player Bar…. The iPad leaves out what it can't do yet: Guest
and a second Google account, Move Library, the grid zoom and Customize Watch Page. Without a
personal account the picture opens You, as on the iPhone. Every tab of the source is the tab
view's, the hidden ones too, so the menu opens a hidden one as the Mac does, with no tab of the
bar selected. Appearance is the Mac's setting (`SettingsManager.appearance`), set on the app's
windows, so sheets and covers follow it; the iPhone has no control for it and stays System.

A selected tab that leaves the tab view (the window narrowed or widened to another set of tabs)
gives way to the first tab (`AppRouter.show(tabs:)`).

The same window has the Mac's keyboard commands in the iPad's menu bar (`iPad/IPadCommands.swift`),
with the Mac's keys (`docs/keyboard-shortcuts.md`): the Playback menu (Play/Pause on Space, Next
⌘→, Previous ⌘←, and in YouTube Music Repeat on ⌘R), and in the View menu Back ⌘[, Forward ⌘],
Refresh (⌘R in YouTube, ⇧⌘R in both), Home ⌘1, Explore ⌘2, Library ⌘3 (Playlists in YouTube), the
source switch ⇧⌘Y and Search ⌘F. While text is being typed, Space, ⌘← and ⌘→ are the text's, as
on the Mac (`IPadTextInputFocus`). Back closes the page on top of the tab and does nothing on its
first page; Forward opens again what Back closed, the system's Back button and swipe included,
until another page is opened or another tab picked (`AppRouter.goBack`, `goForward`). ⌘F opens
Search with the keyboard in its field and never leaves it. A compact window and the iPhone have
none of these: their tabs aren't the Mac's. The wide
YouTube tabs are the places the narrow tab bar can hold, so a tab both sets have stays on
screen, with its pushed pages.

The app has one window, as the Mac has one main window: the player, the router and the bar's
place belong to the app, so a second window of another width would move the video under the
first. `Info.plist` sets `UIApplicationSupportsMultipleScenes` to false; Split View and Slide
Over beside other apps still work.

## Players on iPhone and iPad

`YouTubePlayerService` is the Mac's. Behind its `YouTubeWatchPlaybackControlling` stands
`MobilePlaybackController` (`Sources/SpectoMobile/Player`), which picks per video:

- the **web player** (`YouTubeWatchWebView`, shared with the Mac) for most videos;
- **Specto's own player** (`NativeVideoPlayer`, `AVPlayer` on the video's HLS stream) for the
  videos `YouTubeStreamResolver` finds a manifest for.

The service gives a video 15 seconds to start and then cancels the load, which leaves the video
paused until Play loads it again. On a phone that wait must count from the moment a player has
the video, so `MobilePlaybackController` calls `extendPlaybackLoading()` when it hands the video
to the web player or to Specto's own: looking for a stream, and waiting for a page to change its
video in place, come before that and took their seconds out of the same wait. An advertisement
before the video moves the wait on for as long as the page reports one that plays and moves.

YouTube refuses some videos: one for a channel's members, a private one, one that waits for an
age check. Its page then shows YouTube's message and never starts, and the wait would end in a
video that Play only makes wait again. So while a video is waited for in the web player,
`MobilePlaybackController` asks the page every second what YouTube told it
(`YouTubePagePlayability`, the `playabilityStatus` of the page's player response). A refusal ends
the wait at once: `refusal` carries YouTube's reason, and `VideoPlayerView` shows it over the
video's still with Try Again, which loads the page afresh. The page is not asked while another is
on its way: until the new page is there, the old one would give its old answer about the same
video. And on a page that was given the video in place of another, only an answer that names the
video counts: the player names the new video at once and keeps the last one's answer for a while.

WebKit pauses the web player's video the moment the app leaves the screen, and lets it be started
again there, so `PlaybackSession` starts it again (`WebVideoBackgroundKeeper`). Three things in it
are there because an iPhone showed the need (a trace of a day's use, 2026-12-04):

- It goes by the app's own notifications, not by the scene's phase. What was playing is noted at
  `willResignActive`, while the player service still knows; the watch starts at
  `didEnterBackground` (`WebVideoLeavingNote`). A pause made in between is the viewer's: the app
  can stay on screen under Control Center, be paused there, and then be locked, and by then the
  service has heard of that pause, while WebKit's own is too new to have reached it. The one
  time the service is not gone by is when the app is passed through (back from the background,
  never active, away again) within five seconds of leaving: it may still be behind then.
- What the video is doing is asked of its page (`YouTubePageVideoState`), every time. The service
  hears of WebKit's pause from the page's reports, and one came 1.3 seconds late: the old check
  went by the service, saw a video that played, and left it silent until the app was opened again.
- The video is started after a wait, not at once. Started in the same moment it was paused, from
  the page's own `pause` handler, it played in name only, its position standing still for as long
  as the app was away. The wait is 120 ms. The sound is missing for that and for the quarter of a
  second the app takes to get to it while it leaves: 0.23 to 0.24 s, against 0.6 to 0.75 s with
  the 450 ms it began with. A trace build tried waits of 0, 120, 250 and 450 ms by turns over two
  days of use (2026-12-06), and all nine starts took, two of them at 120 ms. That is few: a video
  left standing in the background is the first thing to suspect this wait of.

Not solved: now and then the app itself does not run for about two seconds after it left the
screen, so the keeper restarts nothing and the video is silent for that long or for the whole
stay. A trace on the device (2026-12-06 to 2026-12-10, with the 120 ms wait) showed it three
times, with Low Power Mode on and off: nothing of the app's ran for 1.7 to 2.3 s after
`didEnterBackground`. Whether its main thread was held or the process was stopped is not known; a
heartbeat from another thread would tell. The same trace never caught a song being left and
come back to, only videos, so whether the return to a song still stutters is not measured.

The app asks iOS for background time until the video plays again: a silent app that has left the
screen may be stopped at any moment. The own player needs none of this.

`PlayerOverlay` is the controls for both. `YouTubeWatchSurfaceView` hosts whichever view draws the
video; it is handed `engine` and `surfaceRevision` as values, so change `surfaceRevision` whenever
the drawing view may be a new one. ADR-0078 has the reasons, and what YouTube refuses.

The controls go a few seconds after the last touch of a playing video, but not while the gear's
menu is open: they stay until it closes, and the count starts again then. The gear is a UIKit
button for that (`PlaybackOptionsButton`): a `UIControl` is told when its menu opens and closes
(`contextMenuInteraction(_:willDisplayMenuFor:animator:)` and `…willEndFor…`), and SwiftUI's
`Menu` tells nothing. A control over the video that opens a menu of its own needs the same.

The video's page (`WatchPage`) covers the tabs and is put away into the mini player by
`WatchPageDrag` and `MiniPlayerMorph`. To see such a move, record it: start
`xcrun simctl io <device> recordVideo --codec h264 move.mov`, drag with the simulator tool's
`touch_path` (a plain swipe is too coarse to be taken for a drag), stop the recording with
`pkill -INT -f recordVideo`, and cut it into frames with `ffmpeg`. A screenshot after the fact
shows only where things ended.

## Motion on iPhone and iPad

`Views/Components/Motion.swift` has what screens use: `.buttonStyle(.pressable)` (`.pressableRow`
for a row as wide as the screen, `.pressableSymbol` for Play, Next, Close) in place of `.plain`
wherever a tap opens or plays something, `.arrives(isLoaded)` on the view that holds both a
page's content and its spinner, `.transition(.pageOverPage)` for one whole page taking another's
place over something that must not show through, and `WindowDissolve.over { … }` for a change
that replaces everything in the window. `TabSlide.swift` slides an iPhone's tabs past each other
and moves the tab bar (`TabBarMotion.settle(after:)` around the change that brings the mini
player in or takes it away). An iPad's tabs fade one into the other instead, told to by
`TabSlideFromOutside`, a view beside the tabs: the iPad's tab bar shares its row with a screen's
own toolbar buttons only while the tab's screen is a navigation stack and nothing else, and a
probe inside the screen moved the buttons to a row of their own. ADR-0078 has the reasons.

A page that is pulled down to refresh is a `RefreshableScrollView { await refresh() } content: { … }`,
not a `ScrollView` with `.refreshable`: under lazy stacks the system's slide back up is dropped
as it starts, and the page stays a spinner's height low (ADR-0078, Motion). Inside the refresh,
state of the page's own may change freely; in a bare `.refreshable` that cancels the refresh.
To see the fault or its absence in a simulator the refresh has to outlast the finger: signed
out it is over in half a second, so slow it down for the check.

Home and Music's Home wait for `AuthService.state` to leave `.initializing` before they load
(`.task(id: authService.state.isInitializing)`). The saved sign-in is read about 0.4 s after
the first screen's task starts (measured in the simulator); a feed asked for in that time is asked for signed out, and
nothing asks again. Home showed Continue Watching alone after a cold launch: the feed had come
back empty, and the history, asked for a moment later, signed in. A screen that only shows
anything signed in keys its task on `hasPersonalAccount` instead, as Subscriptions does.

To check a move, record it and read every frame (`ffmpeg`'s scene filter skips slow, even motion):

```bash
xcrun simctl io <device> recordVideo --codec h264 --force move.mov   # wait for "Recording started"
ffmpeg -i move.mov -vf "select='between(t,4,5)',scale=150:-1,tile=8x4" -frames:v 1 -fps_mode passthrough sheet.png
```

SwiftUI's own complaints about a layout are in the simulator's log:

```bash
xcrun simctl spawn <device> log show --last 10m --style compact \
  --predicate 'process == "Specto" AND subsystem == "com.apple.runtime-issues"'
```

## Home on iPhone and iPad

Home is three parts, `HomePart`: Continue Watching, Categories and Recommendations, in that
order unless Settings ▸ YouTube ▸ Home (`HomeLayoutScreen`) says otherwise; each can be turned
off. The model is the Mac's too (`Sources/Specto/Models/HomeLayout.swift`, ADR-0081):
`HomeLayout` turns `SettingsManager.shownHomeParts` into the blocks `HomeScreen` draws, top to
bottom. The order and the switches are stored here (`MobileSettings`), and only once somebody
changes them.

Categories are the feed's own shelves and its topics. By default they are a row of glass buttons
(`CategoryButtons`, drawn with the shared `ChoiceChip`), All first, right above the
recommendations wherever Categories is in the order. A button puts its category's videos in the
recommendations' place, with what is above the row and the row itself left where they are, until
All is picked again. With buttons the view model loads no topic's rail up front
(`loadsTopicRailsUpFront`); a topic is asked for when its button is tapped (`HomeTopics`). With
Categories as Buttons off, each category is a row of videos. ADR-0079 and ADR-0081 have the
reasons and what is not done.

`[YouTubeVideo].forFeed` is a list as a feed shows it: without the videos only a channel's paying
members can watch, while Hide Members-Only Videos is on. Use it where a list is YouTube's
suggestion (Home, Subscriptions, Explore, search, Up Next), not where it is the account's own or
a channel's own (Continue Watching, History, playlists, a channel's page).

A list of videos (`VideoGrid`) asks for its next page when one of its last four cards comes into
sight, in the grid's task and not the card's: the card only marks where the list ended
(`askedAfter`). Asked in the card's task, the request went with the card: a fast flick took the
card off the screen while the page was on its way, and the list stood at its end until a card
came back into sight. The grid's task goes only with the grid, so a list that is put away takes
no late page. Found on a channel's page in the simulator on 2026-12-11; Home, Subscriptions,
History and search read through the same grid.

A picture (`RemoteImage`, shared with the Watch) keeps what it shows in its own state. Its task
takes a picture that is already in `ImageCache`'s memory into that state at once, and asks again
after 2 and then 6 seconds for one that did not come, for as long as the card is on screen: the
cache keeps no record of a failure, so one lost request left a card grey until it went off screen
and came back. Before 2026-12-11 the task returned as soon as it found the picture in memory and
left the drawing to the body's own lookup, which the body does only when something makes it draw
again. Grey cards were seen twice on Home's last row in the simulator, in the first two launches
of a fresh install, and five tries with an emptied cache did not bring them back, so the cause is
not known; these two changes close the two ways the code could leave a card grey.

In a row of videos (`VideoShelf`) every card keeps room for two lines of title and two of details
(`VideoCaption(keepsHeight:)`). The row is as high as its first card, and a card after it with
more lines was pressed into that height: its picture came out smaller than its neighbours'.

## What the app draws in a navigation bar

The switch between YouTube and YouTube Music, the bell and the account picture are drawn by the
app on glass of one height, `BarControl.height`, with the bar's own glass turned off for them
(`.barControlGlass(isRound:)`, `.sharedBackgroundVisibility(.hidden)`). Left to the bar, a
picture came out an oval, and drawn apart from it at another size it stood beside a taller
button. A new control for that row goes through the same modifier.

What goes on that glass is a symbol, a picture, or a symbol and a text in an `HStack`: not a
`Label`. The switch was a `Label` with `.labelStyle(.titleAndIcon)` at first, and in the bar it came
out as the symbol alone in a corner of the glass (seen on an iPhone, 2026-12-10).

## A video's page on iPhone and iPad

Under the title and the channel, what can be done with the video is symbols without words on two
pieces of glass (`WatchActions`): the user asked for symbols alone on 2026-12-10. Like and Dislike
stand on one, a hairline between them; Share, Watch Later, Add to Playlist, Lyrics and the music
player's page on the other, each with the same share of it. A symbol that is on (a like, a
dislike, Watch Later) is filled and takes the app's color. Each has its name for VoiceOver. A new
action is a symbol on that glass, not a labelled button.

Together the two are as wide as the cards under them: with four symbols or more, the second piece
takes the width the rating leaves, up to 72 points a symbol. With fewer (no account) it is as wide
as its symbols need. The glass is at least 46 points high and grows with larger text.

A circle of glass for each symbol came first, and did not hold up on the phone: at the user's
smaller text size they were dots 38 points across, 18 points apart, in a row that ended short of
the page's edge. Do not go back to it.

The glass takes no touches; each symbol gives under the finger (`.pressableSymbol`). Glass that
answers a touch, put around several buttons, has not been tried on a device here.

The chapters have their pictures only where the pictures differ. YouTube gives every chapter of a
fresh video or a stream the video's own picture; there the chapters are cards of a time and a
title.

The description, the comments and the live chat are cards of one kind: a heading, a chevron at
its end, a fill of `.quaternary`. The description's chevron turns when the card unfolds, and its
heading folds it again. Folded, the card shows the start of the text as one paragraph: with the
text as written, an empty line among the first three stood as a hole at the foot of the card.

An iPhone turned sideways on the page opens the video over the whole screen, and turned upright
again goes back to the page (`SidewaysFullScreen`, on `RootView`). It makes the full screen
button's own request (`YouTubeVideoWindowController`), so the web player and the own player go
the same way. Only the turn itself opens it: left by its button with the phone still sideways,
full screen stays closed until the phone has been upright. Going back needs a turn from sideways
to upright, so full screen opened by its button with the phone upright stays. Nothing happens on
the music player's page, for a short opened as a video, while a sheet is over the page (comments),
in the Shorts tab, or on an iPad in any window. With the system's rotation lock on, iOS is
expected to report no turn, so the phone stays on the page and the button works as before; that
has not been checked on a device, and neither has the turn itself.

## A channel's page on iPhone and iPad

Subscribe, the tabs and the order of the videos were three rows of capsules, one under another,
each a little unlike the next; the user called the page ugly on 2026-12-10. Each of the three has
its own form now, and there are two rows where there were three:

- **Subscribe** is the page's one wide button, as high as a bar's control
  (`SubscribeButton(isWide: true)`): glass in the app's color while it asks, plain glass with a
  checkmark once subscribed, and the bell beside it as a circle of the same height. Beside a
  channel's name on a video's page it stays the small capsule.
- **The tabs** are words in a row over a hairline (`ChannelTabBar`), with a line of the app's
  color under the one in use; the line slides to the next one picked. The row goes sideways for a
  channel with many tabs, and fades out where the order stands at its end. The page opens on
  Videos (`ChannelScreen.openVideosTab`): Home is not listed, since it repeats the start of
  Videos, and with no tab picked none was marked, the list had no order to pick, and it ended
  with the channel's first page. Until the tab's own first page is in, the list is what the
  channel's first page gave.
- **The order** (Latest, Popular, Oldest) is the one in use, in words, at the end of the tabs'
  row; a tap opens the others in a menu. A channel's filters, where it offers them, stay chips
  under the row.

A tab with more to it ends in a spinner that asks for the next page while it is in sight
(`NextPageSpinner`, `onScrollVisibilityChange`), once per page token, and in Try Again after a
page that failed, as the Mac's does. Before, a page that failed ended the list for good, and a
channel's playlists stopped at their first page: only the videos asked for more. The spinner
must look for itself whether it is in sight: the tab's content is not a lazy stack, so a task on
the spinner starts with the tab's first page, and with each page's token asking for the next it
read a channel to its last video unasked.

The navigation bar names the channel only while the page does not: before the page has loaded,
and once the page's own name has gone up under the bar. With both, the name stood twice within a
hand's width. The name reports whether it is above the bar's lower edge (`onGeometryChange`,
measured down the screen), and the bar's title fades in and out on that. The bar's lower edge is
where the scroll view's own frame starts. Until 2026-12-11 the bar's height was added to that, so
the edge stood a bar lower, just under the name, and the bar named the channel all the time: seen
only once the page was looked at in a simulator.

The handle stands on a line of its own and the counts on the next; "more" stands at the end of the
description's last line.

## Shorts on iPhone and iPad

Shorts were a grid of tall cards that opened as videos until 2026-12-11. They are a pager now, as
on the Mac (`ShortsScreen`): one short to a page that fills the screen, a swipe up for the next
and down for the one before, and the short the feed stands on plays where it stands.

- **One player.** A short plays in `YouTubePlayerService`, inline, like a video on its page; the
  feed's page takes the video's view (`YouTubeWatchSurfaceView`) while the player has that short
  and nothing lies over the feed. There is no second player and no mini player for it. A page a
  finger only drags past is not started: the feed starts what it has stood on for 150 ms.
- **The end of a short** plays it again (`ShortsFeedPlayback.repeatAfterFinish`, asked through
  `MobilePlaybackController.takesOverAfterFinish` before the queue and Autoplay), unless the
  sleep timer waits for the end of what plays. **Next** on the lock screen or on headphones is
  the next short (`takesOverSkipForward`), and the feed follows the player there (`follow`);
  Previous goes back through the player's history the same way. `RootView` does not open a
  video's page for a short that plays in the feed.
- **Leaving the feed** (back, another tab) stops the short. A video's page or the full screen
  player lying over the feed is not leaving: SwiftUI calls `onDisappear` for what a cover hides,
  so the feed looks at the router and the full screen controller first (`leave`, `wasCovered`).
- **A short's own page** is More → Watch Page: there it is a video like any other, with a mini
  player. Put away, it stays in the mini player while the feed shows its still; a tap on the
  page brings it back into the feed. Asked for beside the open comments (the feed stays in reach
  there), it waits for the sheet to close: the page is a cover of the root, and a cover does not
  go up above a sheet. That order came out of a review on 2026-12-11 and was not seen on screen.
- **Over the video**: the channel (its avatar and name arrive with the short's watch page, since
  the feed's cards name no channel), Subscribe for an account, the title, the views, and a line
  for how far it has played; at the side Like and Dislike (for an account, on the short that
  plays), Comments (`CommentsSheet`, half high over the playing short), Share and More. The
  symbols are white whatever the app's color: a button gives its label the tint, and they came
  out blue.
- **The still** stands in until the short shows a picture of its own (`hasStarted`). A short
  whose page the player gave up waiting for (15 s) stands paused under its still and the play
  mark, and a tap loads it again.
- **YouTube's captions** would stand where the short's own caption does. The feed raises them
  (`YouTubeWatchWebView.liftCaptions`, the page's `--specto-caption-bottom`) and puts them back
  when the short leaves for its own page. The Mac's page reads the same variable and falls back
  to the 4 % it had.
- **Layout** (`ShortPageLayout`): a phone held upright shows the short as wide as the screen,
  under the bars; a wider page (an iPad, a phone on its side) shows it as high as the bars leave
  room for, with round corners and the buttons beside it.
- **No navigation bar** on the feed pushed from You (asked for on 2026-12-11: the bar with Back
  and "Shorts" lay over the video and said nothing). A swipe from the screen's left edge goes
  back. UIKit lets that swipe begin only while the bar is there: without it the swipe did
  nothing in the simulator, so the page answers for the navigation controller's recognizer
  while it is on screen and gives it back when it leaves (`keepsBackSwipe`,
  `Views/Components/BackSwipe.swift`). As a tab the feed keeps the two controls every tab's
  first screen has (the mode and the account), with no title and nothing behind them.
- **A signed-in viewer's shorts play signed out** (`ShortsPageRedirect`, next paragraph).
- **After the last short** comes a page with Refresh: YouTube's Shorts come with Home's bundle,
  which has no next page.
- **The comments sheet** says "No comments yet." when there are none and shows a spinner while
  the video's page, which says where they start, is on its way: opened from the feed it stood
  empty for as long as that took.

### Why a signed-in viewer's shorts play without the account

The first build on an iPhone (2026-12-11, signed in) showed every short standing still under a
play mark that did nothing. Measured on that phone with a temporary trace and a probe:

- The app's own player never has a stream for a short (`noStream`: YouTube's `IOS` client gives
  no HLS manifest for them; the same in the simulator, nine shorts out of nine), so a short plays
  in YouTube's web player.
- With the account's cookies YouTube answers the watch address of a short with
  `303 → http://www.youtube.com/shorts/<id>`, keeping the other parameters. Every form of the
  address does it (`/watch?v=`, `/watch/<id>`, `/v/<id>`, `/live/<id>`; with or without
  `app=desktop`, `feature`, `t`, `autoplay`, `list`; a Safari 17 or a Safari 26 name), for every
  short tried. The sign-in cookies alone are enough; without them, or with only the other
  cookies, the answer is `200` and the watch page. A guest's request from a Mac got `200` for the
  same short, which is why the simulator never showed it.
- The web player's navigation rules let in the watch page of the expected video and nothing else
  (`WebPlaybackDocumentGeneration`), so the redirect was cancelled (WebKit's error 102), the load
  was reported as failed, and the video was left paused with a reload waiting for the next Play.
  Play loaded the same address and met the same redirect.

The Shorts page is another page with another player (`#shorts-player`, a feed of its own), and
about thirty places in the page scripts and their styles reach for the watch page's
`#movie_player`. So the app does not follow YouTube there. The navigation rules recognise the
redirect (`isShortsPage`, on iOS only; the Mac's rules are as they were), refuse it as before, and
tell `ShortsPageRedirect`, which starts the same video again in the store that keeps no cookies,
as a signed-out viewer's videos play. `ShortsFeedPlayback.playsSignedOut` remembers it until the
account changes, so the feed's next shorts do not each fail first; a short opened anywhere else
(a search result, a channel) goes the same way through the redirect.

What that costs: a short YouTube shows only to a signed-in viewer does not start, and the page
counts what it plays for nobody. Likes, comments, Subscribe, Watch Later and the feed itself are
the account's as before: they go through the API, not the page. The account's watch history is
told through the API too (next section).

To see it again on a phone (a Debug build): `xcrun devicectl device process launch --console
--terminate-existing --environment-variables '{"OS_ACTIVITY_DT_MODE": "enable"}' --device
<device> -- <bundle id> -SpectoOpenShorts YES` mirrors the app's log to the Mac while the phone
is unlocked; the player's lines say "YouTube sent the watch page to its Shorts page".

On the iPhone after the fix: the redirect was recognised 170 ms after the load began, the page
without cookies answered `200` 0.8 s later, the short played 2 s after the feed opened and
started over at its end. The Mac's Shorts go through the same rules with the same cookies and
were not looked at.

Seen in the simulator on 2026-12-11 (an iPhone 18 Pro, a guest, YouTube's web player, since the
app's own player found no stream for these shorts): the feed opening on its first short, the
still and then the video, a swipe up and a swipe down, several pages passed in quick swipes, a
tap pausing and starting again, a short of about a minute starting over at its end, the comments
sheet, the More menu, Watch Page and the way back through the mini player, going back out of the
feed (nothing plays on, no mini player), and YouTube's captions above the short's caption.

Once, on the first launch after an install and with another build loading the Mac, the first
short did not start: two loads in a row ran out the player's 15 s and the short stood paused on
black. The next short played, and so did the first one on the next two launches. Why was not
found; the still stays in that state since. It is not the redirect above: a guest gets none.

Seen there the same evening without the bar: the feed opened from You and by
`-SpectoOpenShorts YES`, the short playing, a swipe up to the next one, the swipe from the left
edge back to You with nothing playing on, and the same swipe on You (a page with its bar) back
to Home.

Not seen: the page after the last short and its Refresh, Next and Previous from the lock screen,
YouTube's cookie question and an ad in the feed, Shorts as a tab of the tab bar (and so its bar
without a title), an iPad or a phone on its side, anything that needs an account (Like, Dislike,
Subscribe, Add to Watch Later), the app's own player in the feed, and, on the real iPhone,
anything but the first short starting and playing round: no swipe, no tap, no swipe back.

### The account's history for what plays without it

A page without the account's cookies reports its watching for nobody, so a signed-in viewer's
shorts were missing from the account's history. The app reports them itself
(`SignedOutWatchReporter`, asked for on 2026-12-11), the way YouTube's own player does.

Measured on an iPhone, signed in (2026-12-11, a temporary probe in the app, since this Mac has no
cookies for `api-explorer`):

- The `player` answer the app's `WEB` client gets for the account names the addresses in
  `playbackTracking`: `videostatsPlaybackUrl` and `videostatsWatchtimeUrl`, both on
  `s.youtube.com` (`/api/stats/playback`, `/api/stats/watchtime`) with the parameters `cl`,
  `docid`, `ei`, `fexp`, `ns`, `plid`, `el` (`detailpage`), `len`, `of`, `uga`, `vm`. Beside them:
  `atrUrl`, `ptrackingUrl`, `qoeUrl`, `videostatsDelayplayUrl`, `youtubeRemarketingUrl`, unused.
- A `GET` of the playback address with `ver=2`, a `cpn` (sixteen characters naming the playback)
  and `cmt=0`, carrying the account's cookies and no other sign-in header, answers `204`. The
  short was not in `FEhistory` before and was there four seconds later.
- A `GET` of the watch-time address with the same `ver` and `cpn` and `st=0`, `et` and `cmt` (the
  seconds watched) answers `204` too. What YouTube makes of it was not seen.
- A signed-out `WEB` `player` request from the Mac is refused ("The page needs to be reloaded"),
  so there is nothing to compare a guest's addresses with.

What the app does (`YouTubeClient.beginWatchReport`, `finishWatchReport`, `YouTubeWatchReport`):

- Once a video has played for a second without the account while an account is signed in, it
  asks `player` for the addresses and then the playback address. That is the web player in its
  cookie-free store (a short) and Specto's own player, whatever it plays: `YouTubeStreamResolver`
  asks YouTube signed out (added 2026-12-12, asked for that day). A short that only flashed by is
  not reported. The web player with the account's cookies reports for itself.
- When the video is left (another one starts, the feed is left, the account changes), it asks
  the watch-time address with the seconds the video really played, by the clock, no more than
  its length. A short that went round has played whole. A live stream's addresses say `len=0`
  and its position is its place in the part that can be wound back, so neither is used for it.
- The account's cookies go only to `https://s.youtube.com`, to one of the two paths, for the
  video that was asked about (`docid`). Anything else in the answer makes no report.
- A redirect in answer to a report is not followed: the cookies ride on the request by hand
  and would go along with it (`YouTubeWatchReportRedirectRefusal`; a test without it saw the
  request go on to the other host).
- Nothing is reported for a brand account: the cookies name the primary account, and how
  YouTube tells a brand account's watching apart was not measured.
- What was begun for one account is not finished for another.

Seen on the iPhone with the reporter built in (2026-12-12, the app's log over `devicectl`): the
first short of the feed was sent to the Shorts page, played signed out, and the log said "Watch
report: playback reported"; when it was left, "Watch report: 20 s watched reported". No report
failed. The history itself was looked at only with the probe of the day before; what the watch
time changes in YouTube was not looked at.

Seen on the iPhone with the own player included (2026-12-12): a public video YouTube's `IOS`
client gives an HLS stream for played in the own player, and the log said "Watch report:
playback reported". Another video took its place 169 seconds after it began (126 of them with
the app in the background), and the log said "Watch report: 169 s watched reported": the clock
kept count with the app put away. Not seen: a live stream in the own player (four streams that
were live that day had no HLS stream and play in the web player).

Not done: an app that is closed while a video plays has said that it began and not how long it
played (YouTube's own player says it every few seconds; how YouTube counts repeated watch-time
requests of one playback was not measured). The Apple Watch also plays signed out, and reports
nothing.

`swift run api-explorer --youtube watch-report <videoId>` prints the shape of the addresses (no
values) for the signed-out `IOS` client and, with cookies, for the signed-in `WEB` client. It
reports nothing.

## Carried over from the Mac on 2026-12-10

Each of these uses the Mac's own model or view where it compiles on the phone, and none has been
seen on a screen by me: they compile, and the build was installed on the iPhone.

| What | Where | Shared with the Mac |
|------|-------|---------------------|
| Sleep timer | The gear's menu on a video (its choices made again for UIKit's menu, `PlaybackOptionsMenu.swift`), a moon on the music player's page | `SleepTimer`, `SleepTimerMenuContent` |
| Lyrics from LRCLib | A sheet from the music player's page and from a video's actions (`LyricsSheet`) | `YouTubeLyricsViewModel`, `SyncedLyricsDisplayView` |
| Notifications | A bell on Home with a red dot, the inbox in a sheet (`NotificationsScreen.swift`) | `YouTubeNotificationsViewModel` |
| Explore | A page under You, and a choice for the tab bar (`ExploreScreen`) | `YouTubeExploreViewModel` |
| Shorts | The same two places (`ShortsScreen`): a grid of tall cards at first, a pager since 2026-12-11 ("Shorts on iPhone and iPad") | `YouTubeShortsViewModel` |
| Not interested, Don't recommend channel | A long press on a video on Home, with Undo (`FeedbackToastOverlay`) | `YouTubeHomeViewModel.sendFeedback` |
| Copy Link | A long press on any video | |
| A channel's About panel | The description and "and 7 more links" on a channel's page open it (`ChannelAboutSheet`) | `YouTubeChannelViewModel.loadAbout` |
| The notification bell | A menu beside Subscribed on a channel's page, the same glass and height (`ChannelNotificationsMenu`) | `ChannelNotificationPreference`, `setNotificationPreference` |
| Live chat | A card on a live video's page, the chat in a sheet over its lower half (`LiveChat.swift`) | `YouTubeLiveChatViewModel` |
| YouTube Music's Explore, Charts, New Releases, Moods & Genres | Glass buttons at the top of Music's Home (`MusicBrowseLinks`), one screen for all four and for a mood's page (`MusicSectionsScreen`) | `ExploreViewModel`, `ChartsViewModel`, `NewReleasesViewModel`, `MoodsAndGenresViewModel`, `MoodCategoryViewModel` |
| A song's menu: Start Radio, Add to Playlist, Go to Artist, Go to Album | A long press on a song in a list or on a shelf (`songMenu`, `Music/SongMenu.swift`) | `getRadioQueue`; the playlists are the video's sheet (`AddToPlaylistSheet`): a song is a video, a YouTube Music playlist a YouTube playlist |
| Collaborators | A video several channels uploaded shows them in place of the one channel, and lists them with a Subscribe each (`WatchCollaboratorsRow`) | `WatchNextData.collaborators`, `YouTubeChannelSubscriptions` |
| Replies to comments | Reply under a comment or a reply turns the comments sheet's field to it; a reply posted stands at the thread's end (`WatchComments.swift`) | `YouTubeWatchViewModel.postReply`, `CommentReplyDraft` |
| Remove from Watch Later, Remove from Playlist | A long press on a video on Watch Later or a playlist of the account's own (`VideoRemoval`, `PlaylistScreen`) | `YouTubeVideoActions.canEditPlaylist`, `removeFromPlaylist`, `YouTubePlaylistViewModel.removeVideo` |
| Podcasts | Podcasts among the buttons on Music's Home: shelves of shows and episodes; a show's page with Play Latest, Add to Library and its episodes; the account's shows in the Library; shows and episodes among search results (`PodcastScreens.swift`) | `PodcastsViewModel`, `getPodcastShow`, `getPodcastEpisodesContinuation`, `subscribeToPodcast` |

Music's search offers YouTube Music's suggestions while the field is typed in
(`getSearchSuggestions`), as the Mac's does.

A channel's page reads the subscription and the bell again after every change to the
subscription, as the Mac's does: YouTube starts a channel subscribed to anew at its own bell.
A chart of songs is a numbered list on the Charts page only; on Home a shelf stays a shelf.
A mood or genre is a playlist to the parser, with its color where a playlist has its
description; `MusicItemCard` draws it as a `MoodCard` and opens its page.

Radio on the phone plays the song at once and queues YouTube Music's picks when they are named,
unless something else plays by then (`MusicPlayback.startRadio`). Liking a song is on the music
player's page only: `SongLikeStatusManager` has no client on the phone.

A podcast's episodes are all on the show's page, more of them as the list is read to its end;
the Mac shows five and keeps the rest behind Show All. An episode plays as a song does, the ones
after it queued. Where YouTube Music has no podcasts the page is empty: the Mac hides its sidebar
row there (`PodcastsAvailabilityService`), the phone keeps its button. A show added to the library
appears in the Library when that page is next refreshed.

## Carried over from the Mac on 2026-12-11

As above: these compile and were installed on the iPhone, and I have not seen them on a screen.

| What | Where | Shared with the Mac |
|------|-------|---------------------|
| The kinds of result a music search is narrowed to | A row of glass buttons under Music's search field, All first (`MusicSearchKind`, `Music/MusicSearchScreen.swift`) | The client's calls the Mac's `SearchViewModel` makes for its filters, `getSearchContinuation` |
| Listening history | History under Liked Music in Music's Library (`MusicHistoryScreen`) | `HistoryViewModel` |
| Repeat: off, the list, the one song | A button on the music player's page, between Lyrics and the sleep timer (`MusicRepeat`, `MusicRepeatButton`) | The Mac's three modes in its order; `YouTubeWatchPlaybackControlling.takesOverAfterFinish` |
| The queue in another order | Up Next: a long press drags a song, Shuffle in the bar shuffles what is queued | `moveInQueue` |
| An artist's Subscribe, mix and "See all" | The artist's page (`Music/MusicArtistScreen.swift`) and the lists behind it (`Music/MusicArtistListScreens.swift`) | `ArtistDetail`, `TopSongsDestination`, `ArtistSeeAllDestination`; the client's calls the Mac's artist view models make |
| The menus of albums, playlists and artists | A long press on one, on a shelf, in a search or in an artist's grid of albums (`Music/MusicItemMenus.swift`) | `QueueSongMetadata`, the links of `ShareService` |
| Like and Dislike in a song's menu | A long press on a song (`SongRatingItems`, `Music/SongMenu.swift`); Liked Music lets go of a song that is unliked | `SongLikeStatusManager` |
| Disliking a comment | A thumb down after a comment's Like (`WatchComments.swift`) | `YouTubeWatchViewModel.dislikeComment` |
| Clearing the image cache | Storage in Settings: its size and Clear Cache (`ImageCacheSection`) | `ImageCache` |

The buttons are Home's category buttons (`GlassChoiceRow`, `ChoiceChip`); they stand under
the field while results or the wait for them are on the screen, and go while suggestions are.
All is the mixed search drawn as shelves, as before. Any other kind is one list of rows, more of
it as it is read to its end; a page that brings nothing new ends the list. The kind stays for the
next thing searched, as on the Mac. The phone keeps its own screen in place of the Mac's
`SearchViewModel`, which empties the results as soon as the field changes; so the mixed search
has no fallback to the single kinds when it comes back empty, which the Mac's has.

The field and the kinds are a bar (`safeAreaBar`), on YouTube's search as well: the list fades
out under the whole of it. As an inset (`safeAreaInset`) the bar let rows and covers show through
between the field and the kinds. Every new search and every kind picked starts at the top of its
list; the list before it may have been read far down, and the new one used to appear scrolled.

A shelf (`MusicShelf`) is at least a cover high. Its row is as high as the cards it has made,
and a shelf reached by a fast flick had made none: it stood with no height, so none of its cards
were on screen to be made, and it stayed a title with nothing under it.

Play and Shuffle on a page (an album's, a playlist's, an artist's, a podcast's) stand on the
rows' margin (`MusicLayout`): the header keeps its wider margin for the words, and the buttons
reach out of it by the difference. On an artist's page an album has no artist to name under its
title, and shows its year there.

The lyrics sheet (`LyricsSheet`) keeps its task, its title and Done on a view of its own. They
were on a `Group` that held only `if let model`: with no model yet the group is nothing, so
SwiftUI put them on nothing, the task that makes the model never ran, and the sheet opened blank.

The history is songs by day, a tap playing on through that day's songs. It reads its first page
again a few seconds after another song starts, as the Mac's does.

Repeat is the phone's own, since the Mac's lives in `PlayerService`, which the phone does not
compile. The shared player asks its playback controller, when a video has played to its end,
whether it takes over what follows (`takesOverAfterFinish`, false on the Mac); the phone's
answers for songs (`MusicPlayback.repeatAfterFinish`). The one song starts over: Play after the
end does that in both of the phone's players. The list starts over when the queue has run out:
its first song plays and the rest is queued again (`MusicPlayback.list`, which a radio's songs
join). Next does the same at the end of a list that repeats, wherever it is pressed: the
player asks the controller before it looks for a related video (`takesOverSkipForward`). The
sleep timer's "when this ends" comes before a repeat. The mode is kept between launches
(`settings.mobile.music.repeat`).

An artist's page has two rows of buttons the same size under the name: Play and Shuffle, then
Mix and Subscribe, as far as the artist has them (Subscribe for a signed-in account). Shuffle
asks for all of the artist's songs first, as on the Mac, and shuffles the page's own if they do
not come. Mix plays the artist's mix in a new order each time; it is the first batch YouTube
Music names and does not go on for ever, since the Mac's continuation lives in `PlayerService`.
Either is dropped if something else is started while its songs are on their way
(`youtubePlaybackIntentGeneration`). Subscribe carries YouTube Music's own words and count.
The page shows five songs and "See all" (`MusicArtistSongsScreen`), then the artist's latest
episodes, then the shelves in YouTube Music's order (`orderedSections`), then the artist's
podcasts. A shelf has "See all" where YouTube Music keeps a page behind it
(`ArtistDetail.moreEndpoints`): a playlist's page, a grid of every album, or a list of every
episode (`MusicArtistSeeAllScreen`). The grid is offered on the two album shelves only and the
list on the episodes only; the Mac opens its list of episodes for any shelf whose page is an
artist's. An episode plays as a song does, as on the Mac. The parser keeps one such page per
kind of shelf, not per shelf, and tells Albums from Singles by the shelf's English name: an
artist with two playlist shelves gets the same "See all" on both, here as on the Mac.

An album's menu is Play, Play Next and Add to Queue (the last two while something plays), Go
to Artist, Share and Copy Link; a playlist's is Play and its link; an artist's is the link.
Play asks for the songs first and is dropped if something else is started meanwhile; what is
played or queued is the first page YouTube Music gives, which is all of nearly every album and
the first hundred or so songs of a long playlist. An album's songs carry the album's artists
and cover, as the Mac queues them (`QueueSongMetadata.albumSongs`). A failure is a toast.
These are the Mac's menus without favorites and without a playlist's Add to Library
(`ItemContextMenus.swift`): the Mac's playlist menu has no Play Next or Add to Queue either,
and Start Radio is in a song's menu on both.

A song's menu rates it in the Mac's words: Like, or Unlike once it is liked; Dislike, or
Remove Dislike. The song that plays is rated through the player (`toggleLike`,
`toggleDislike`), so the button on its page and the menu agree; any other song through
`SongLikeStatusManager` with the music client, which also keeps what the lists know. The
player's own Like tells the manager too. What a list shows for a song it has no rating of is
Like, as on the Mac. Liked Music reads its list, page by page, through the manager
(`beginLikedMusicRequest`, `reconcileLikedMusicTracks`) and leaves out a song whose like was
taken back since. A rating YouTube Music refuses is a toast. None of this was tried against a
live account: the calls are the Mac's.

The Mac puts a subscribed artist into its Library at once (`LibraryMutationActions`). The phone
has no Library model to put one into: it counts such changes (`MusicLibraryChanges`, an artist
subscribed to or a podcast added), and Music's Library reads its page again the next time it
comes on screen after one. Whether YouTube Music's page has the change by then is not
verified.

## Still on the Mac only

Found by comparing the two apps on 2026-12-11. From this branch's own base (the Mac at 1.2.0):

- Music's player: shuffle as a mode that can be turned back off, undo and redo of the queue,
  saving it as a playlist, keeping it between launches, Smart Shuffle. The Mac's music player
  is `PlayerService`, which the phone does not compile: its music plays through
  `YouTubePlayerService`.
- Music's pages: a mix that goes on past its first batch; Add to Library for an album or a
  playlist, on its page and in its menu (the Mac asks its Library model whether it is there
  already, and the phone has none); favorites on Home; uploads in the Library; YouTube
  Music's own synced lyrics and romanization.
- YouTube: making and deleting playlists, "Most replayed" and frame previews
  on the progress bar, an audio track or captions kept for one channel, Report, what goes below
  or beside the video.
- The app: light, dark and True Black, an accent color, the page it opens on, the What's New
  sheet, Siri and Shortcuts, Last.fm, "Ask about this video", summaries and the other Apple
  Intelligence features (Foundation Models, marked for macOS in `Services/AI`).
- Replies are written in the comments sheet only: an iPad's comments beside the video have no
  field.

Added to the Mac after 1.2.0, and in the shared code since the Mac's main branch and this one
came together (2026-12-13), but with no screens here yet: the first-launch tour (ADR-0067),
Guest mode with a library and feeds kept on the device, up to five Google accounts, Move
Library, and its player's memory work. The shared player has these switched off here, through
the Mac's `SettingsManager` and what it says for iOS: the Lighter Video Player
(`youtubeLighterPlayerEnabled`, ADR-0075) is off, a video left while playing goes to the mini
player (`youtubeLeaveVideoBehavior`), and
`MobilePlaybackController` never offers its page for freeing (ADR-0074), so the Mac's unloader of
paused pages has nothing to do here.

Not for iOS at all: Discord Rich Presence (a local socket to the desktop app), the equalizer (a
Core Audio process tap), AppleScript, the Dock and menu bar, Sparkle, and the Mac's windows (the
mini player, Float on Top, the video window).

## Settings on iPhone and iPad

`SettingsScreen` is the account and what holds for the whole app. A setting that belongs to one
part of the app goes on that part's page: `YouTubeSettingsScreen` or `MusicSettingsScreen`
(`Views/Screens/SettingsPages.swift`). The add-on's review sheet is presented by the screen that
shows `AddonsSection` (`View.adBlockerSetup`), so the two stay on the same screen.

## Web views on iPhone and iPad

- A web view never sets `customUserAgent`; `WebKitManager.applyDesktopClassBrowsing`
  (`Sources/SpectoMobile/Services`) asks WebKit for its desktop mode instead. With a Mac user agent
  string `navigator.platform` stays "iPhone" and YouTube stops the stream about a minute in.
- `YouTubeWatchWebView.inlinePlaybackScript` gives every `<video>` the `playsinline` attribute an
  iPhone needs to play inside the page.
- Signed out in Europe, YouTube's cookie question used to pause the page's player until it was
  answered, and again for every player made: a signed-out player's store keeps nothing. That
  store now starts with the answer "Reject all" in it (`PlaybackConsentCookie`, the Mac's), so
  the question does not come. `CookieChoice` stays for a page that asks all the same.
- The watch page's address carries `app=desktop` (`YouTubeWatchWebView.watchURL`). In desktop mode
  an iPhone looks like a Mac with a touch screen, which is how YouTube recognizes an iPad, and some
  sessions get a script at the top of the page that sends such a device to m.youtube.com. The
  document stops loading at that script, the move is refused as a foreign page, and the player
  stays black with nothing logged. The script leaves a page with an `app` parameter alone.

## Ad blocking on iPhone and iPad

Specto's own player plays a stream without ads. In the web player ads are uBlock Origin Lite's
job (Settings → Ad Blocking), loaded the way the Mac loads it (`docs/extensions.md`, ADR-0014).
An ad blocker that loads and does nothing reports no error anywhere, so check what it does to
the page: `-SpectoTraceAdBlocking YES` logs, every five seconds,

- `guarded`: uBlock's script stands in front of `ytInitialPlayerResponse`, the answer YouTube's
  player reads its ads from;
- `adPlacements`, `adSlots`, `playerAds`: whether that answer still lists ads;
- `adShowing`: whether the player is showing one;
- `adServerReached` against `plainServerReached`: whether a request to an ad server gets out
  while one to an ordinary server does. The network rules take up to a minute after the first
  launch with a new version of the add-on; after that they are there from the start.

With the add-on turned off the same video shows `guarded: false`, ad fields, and often an ad.

WebKit builds uBlock's network rules into one file of about 91 MB in the app's
`Library/WebKit/<bundle id>/WebExtensions/Default/<add-on id>/`, and takes that file again at the
next launch when the rules are the ones it built last. They are, since the add-on has an address
under Safari's scheme (`WebExtensionAddress`, ADR-0014): before that uBlock took the app for
Chrome, added rules for the session at every launch, and WebKit built the file three times per
launch (2026-12-04: 91 MB, 91 MB, 117 MB, six minutes in a simulator). With an address that
stayed, this app's until the code came together (2026-12-13), a launch built nothing; the first
launch after the add-on or its lists change built twice. Since then it takes the Mac's address,
new at every launch (privacy: a lasting one lets a site tell one install from another). On the
Mac that builds nothing either, since the rebuilds came from the session rules, not from the
address changing; on an iPhone or iPad it has not been measured yet. To watch, list
that folder while the app starts: a build is a file named `ContentRuleList` and six characters
that grows, and `State.plist` holds the hash (`LastLoadedDeclarativeNetRequestHash`) and the
address (`LastSeenBaseURL`). `simctl install` moves the app's data to a new container, so ask
`simctl get_app_container <device> com.czubaker.Specto data` for the path after every install.

An app closed during a build leaves the unfinished file behind for good. A simulator that tests
had restarted often held fifty of them, 3.3 GB. `UnfinishedRuleListFiles` removes the ones left
untouched for an hour, at launch, on the Mac as well; it logs how many under `Extensions`.

The add-on updates itself from its project's releases (ADR-0045): asked once a day when the app
comes to the front, downloaded beside the installed version, swapped in before extensions load at
the next launch. To watch it happen in a simulator, set the entry's `version` in the container's
`Library/Application Support/Specto/extensions.json` to an older tag and launch twice: the first
launch logs "Update … is waiting", the second loads the new version.

## Running in a simulator

```bash
xcrun simctl install <device> .build/xcode-mobile/Build/Products/Debug-iphonesimulator/Specto.app
xcrun simctl launch <device> com.czubaker.Specto -SpectoMuted YES -SpectoOpenVideo <videoId>
```

Debug builds read these launch arguments (`MobileDebugLaunch`), for runs where nothing can tap:

| Argument | What it does |
|----------|--------------|
| `-SpectoMuted YES` | Volume 0. A muted video is not sound to iOS: it stops about fifteen seconds after the app leaves the screen. |
| `-SpectoVolume 0.01` | Almost silent instead, for checking the background and the lock screen. Turn the simulator's own volume down too. |
| `-SpectoOpenVideo <videoId>` | Opens the video's page. |
| `-SpectoOpenSong <videoId>` | Plays it as a song, the way a tap in YouTube Music does. |
| `-SpectoOpenShorts YES` | Opens the Shorts feed, as the Shorts row under You does. |
| `-SpectoDownload <videoId>` | Downloads the video, as its Download button does, and logs every three seconds how far it is ("Test run: download downloading, 50%"), then how it ended: the height, the size, YouTube's reason when it refused, the title. |
| `-SpectoCancelDownload <seconds>` | With `-SpectoDownload`: removes the download that long after it was asked for, as Cancel Download does, and logs whether it is still listed and what is downloading. |
| `-SpectoDownloadHeight <height>` | With `-SpectoDownload`: the quality, as chosen in the sheet (1080, 720, 480, 360, 240, 144); 720 without it. |
| `-SpectoOpenDownloads YES` | Opens the Downloads list. |
| `-SpectoOffline YES` | Makes every request fail, as without a connection: the app's own end as "not connected to the internet", and its web views are sent to a proxy nobody listens on (`DebugOfflineMode`). A simulator has the Mac's network and no Airplane Mode, so this is how a downloaded video is seen playing "offline" there. It is not the phone without a connection: check that in Airplane Mode. |
| `-SpectoOpenDelay <seconds>` | Opens it that much later, for what only settles a while after launch. |
| `-SpectoPictureInPicture <seconds>` | Asks for Picture in Picture that long after the video starts. |
| `-SpectoPutAway <seconds>` | Puts the video's page away that long after the video starts, as its Minimize button does. |
| `-SpectoPlayPause <seconds>[,<seconds>…]` | Presses the player bar's Play/Pause at each of those times (iPad, wide window). |
| `-SpectoLiveTrace <seconds>` | Follows a live stream in the log, a line a second: the player that has it, the bar's position and length, the own player's place in the stream. That long after the video starts it does what a tap on the bar's Live does, and follows for twenty seconds more. A live stream plays at once and goes into the account's watch history: it needs the user's OK. |
| `-SpectoSlowPage <times>` | Runs the video page's way up from the player bar, and its way down into it, that many times slower, after a still moment at the start (a fifth of a second for each time). For screenshots of the way, with `-SpectoPutAway` and `-SpectoReturnToPage`. |
| `-SpectoArrivalWait <milliseconds>` | How long the video's page stands on the player bar's picture, drawn, before it grows from it. 0 is none, as on the iPhone; a wide iPad window waits two frames without the argument. |
| `-SpectoReturnToPage <seconds>` | Takes the video back to its page, as a tap on the player bar's video does. |
| `-SpectoCustomizePlayerBar YES` | Opens Customize Player Bar at launch, with no video needed (iPad, wide window). |
| `-SpectoCustomizeTabs YES` | Opens it on its Tabs page instead. |
| `-SpectoTitleCheck <seconds>` | That long after launch, and that long apart, opens Home, pushes Explore on it, pushes Settings on it and Explore over Settings, opens Explore as a tab the bar hides, opens Watch Later and pushes Explore on it, goes back to Home, then narrows the window and widens it again. At each step it logs the titles of the stack on screen, the large-title mode each asks UIKit for, and what the Back button's menu offers (iPad, wide window). In YouTube Music: Home, New Releases and Home again. Nothing plays. |
| `-SpectoCommandCheck <seconds>` | That long after launch, does what the View menu's Back, Forward, ⌘1–⌘3 and ⌘F do, without a keyboard, that long apart, logging where each leaves the window, and logs each time the menu bar's commands are made, with or without the Mac's menus (iPad, wide window, YouTube). |
| `-SpectoRefreshCheck <seconds>` | That long after launch, sends the account menu's Refresh on the source's home, on a page pushed over it, and under the Customize sheet, that long apart, logging whether it was sent and each page that refreshed (iPad, wide window). |
| `-SpectoOpenBarMenu <seconds>:<n>[,…]` | Opens the player bar's `n`th menu from the right (1 is the rightmost) that long after the video starts, as a tap on it does, and closes it six seconds later (iPad, wide window). |
| `-SpectoScrollToEnd <seconds>` | Scrolls the lists on screen to their ends that long after the video starts, twice, two seconds apart, and logs how far each keeps its content from the bottom (iPad). |
| `-SpectoFullScreen <seconds>` | Opens full screen that long after the video starts, and leaves it twelve seconds later. |
| `-SpectoNarrowAt <seconds>` | Makes the window as one too narrow for the player bar that long after the video starts, and wide again twelve seconds later (iPad). |
| `-SpectoTabFromPage <seconds>` | Picks Subscriptions in the top bar that long after the video starts, as a tap on it over the video's page does (iPad, wide window). |
| `-SpectoSelectTab <tabs>` | Six seconds after launch picks each tab named, comma-separated (`Shorts`, `Watch Later`, … as `TabBarTab.id` names them; `Search` opens Search), in the top bar, as a tap on it does, seven seconds apart, and then the bar's first tab (iPad, wide window). Shorts plays a short at once, which goes into the signed-in account's watch history: picking it needs the user's OK each time. |
| `-SpectoZoomCheck <seconds>` | Steps the grid zoom that long apart, as ⌘+ and ⌘− do: in twice, out four times, then back to the level it found, and logs each level and whether Zoom In and Zoom Out were offered (iPad, wide window, YouTube). |
| `-SpectoTourCheck <seconds>` | Plans the Specto tour as the iPad's first, leaves the welcome card up that long, then does Show Me Around and Next at each step, that long apart, and logs each step shown. Last it forgets the tour again, so the next launch shows all of it (iPad, wide window). With `-SpectoTourCheckStep <anchor>` (`accountMenu`, `search`, … as `TourAnchor` names them) only that step shows, without the welcome card. The player bar's step waits for a video in the bar, so a check with nothing current ends before it. |
| `-SpectoSearchOnce <query>` | `-SpectoSearchOnceAt <seconds>` after launch (six unless set) opens YouTube's Search and sends that one search, on All with no filter, with the keyboard put away, and logs the results' counts and YouTube's filter groups with how many options each (iPad). A signed-in search goes into the account's search history, and into Specto's recent searches on the device: each run needs the user's OK for that query. |
| `-SpectoTraceGrid YES` | Each video grid in a wide iPad window logs its width, zoom and column count as they change. |
| `-SpectoCustomizeAt <seconds>` | Opens Customize Player Bar that long after the video starts, and closes it six seconds later. |
| `-SpectoTabTour <seconds>` | That long after launch, presses the Search button twice before Search was ever opened, selects each tab of the tab bar in turn, that long apart, then pushes a page onto the first, selects another tab and the first again, opens a page over Search and presses the Search button twice (Search again, then back), then narrows the window to the iPad's own tabs and widens it again, logging the tab on screen at each step (iPad, wide window). It leaves out Shorts: that tab plays a short at once, and signed in the short goes into the account's watch history. |
| `-SpectoTracePlayer YES` | Logs every four seconds what the player and, for the web player, its page are doing. |
| `-SpectoTraceAdBlocking YES` | Logs every five seconds what the loaded add-ons do to the web player's page (see Ad blocking). |
| `-SpectoQuality <level>` | Asks for a picture quality (`medium` is 360p). |
| `-SpectoRejectCookies YES` | Presses "Reject all" in YouTube's cookie question. For a signed-out test profile only. |
| `-SpectoPersistentStore YES` | Signed-out playback uses the store signed-in playback uses, the one that keeps cookies. |
| `-settings.mobile.showsMusic YES` | Starts in YouTube Music. Any setting can be given this way, for one launch: `-settings.mobile.music.opensPlayer YES`. |
| `-adBlocking.wasOffered NO` | Shows the first launch's ad blocker offer again, where the add-on is not installed and no video is opened. |

What the simulators can't show:

- The iPhone simulator has no Picture in Picture; the iPad simulator has.
- In the iPad simulator the web player's video never got past its first frame (2026-12-03), at
  any quality; the own player plays there.
- Builds crawl, or hang with no compiler running, while two simulators are booted: both live on
  the external volume with Xcode. Boot one at a time and shut it down before a build.
- A new simulator needs the user's permission before the simulator tool can tap in it.
  `xcrun simctl io <device> screenshot` and the launch arguments above need none.
- A simulator's first boot writes about 1.5 GB of device data, beside Xcode on the external
  volume. `xcrun simctl erase <device>` gives it back, some minutes later.
- A tap lands seconds late while the Mac is busy, and a launch can take over a minute: take the
  screenshot again before deciding a tap was ignored.
- An app opened by a tap takes no launch arguments. `xcrun simctl spawn <device> defaults write
  <bundle id> SpectoMuted -bool YES` keeps it silent all the same; the setting stays through a
  reinstall.

Test clips with parts SponsorBlock marks as not music (`music_offtopic`): `KlyXNRrsk4A` (the
first 49 s), `QcIy9NiNbmo` (the first 37 s).

## Downloads on iPhone and iPad

A video can be kept on the device and watched without a connection
([ADR-0086](adr/0086-downloads-on-iphone-and-ipad.md)). Download is on the video page's row of
actions and in the long-press menu of the iPhone's video cards, the list is under You → Downloads
and Settings → Downloads (a window with the Mac's player bar has no You page, so there it is the
one in Settings). Download asks for the quality first, and shows about how large each would be
(`DownloadQualitySheet`; the sizes are read by `DownloadOption`).

| Where | What |
|-------|------|
| `Sources/SpectoDownloadCore` | The download itself: `VideoCaptureSession` (a web view that plays the watch page, muted), `VideoCaptureScript` (what runs on the page), `MediaCaptureAssembler` and `MP4Boxes` (the tracks' files), `CapturedVideoMuxer` (one MP4 of the two), `DownloadLibrary` (the list and the folders). Also a SwiftPM module, for the API explorer and `Tests/SpectoDownloadCoreTests` |
| `Sources/SpectoMobile/Downloads` | `VideoDownloads` (the line of downloads, the web view's place in the window) and the screens |
| `MobilePlaybackController.start` | Plays a finished download from its file, in the own player |

A download is made by YouTube's own player, so it is checked on the Mac, where the same code runs:

```bash
swift run api-explorer download <videoId> --height 720 -o video.mp4   # signed out, muted
swift run api-explorer download <videoId> --seconds 45                # how fast it goes, without finishing
swift run api-explorer streams <videoId>                              # the sizes the app shows ("as a download")
swift run api-explorer page-streams <videoId> --avc                   # what the player is given and appends
```

`download` ends with how the system reads the finished file. Run it before changing the script or
the assembler, and first of all when downloads stop working in the app.

The files are in the app's `Application Support/Specto/Downloads`: `index.json`, and a folder per
video with `video.mp4` and `thumbnail.jpg` (and `tracks/` while it downloads). A download goes on
only while the app is on screen: off screen it holds and goes on when the app is back, and one the
app's end cut off starts again at the next launch. One that can't reach YouTube waits ("No
Connection") until the app is next opened or brought back. Where a downloaded video was left is
kept in the app's defaults (`downloads.resumePositions`).

In a simulator, `-SpectoDownload <videoId> -SpectoOpenDownloads YES` downloads without a tap and
logs how it went; `-SpectoOpenVideo <videoId>` then plays the file ("Own player: playing the
downloaded file"); with `-SpectoOffline YES` it plays with every request failing. On a device (a Debug build) the
same arguments go after `--` in `xcrun devicectl device process launch --console --device <udid> --
com.czubaker.Specto`, the phone unlocked, and `devicectl device capture screenshot` shows its
screen. As of 2026-12-24 downloads have run in an iPhone Air simulator, signed out, and one short
video on an iPhone Air, signed in; a downloaded video has played without a connection only in the
simulator, with that argument. The ADR lists what is not checked.

## Sound on the Watch

The Watch can't use the web player. `YouTubeStreamResolver` (shared, in `Services/API`) finds an
HLS stream `AVPlayer` can open, and `WatchPlayer` plays its sound-only playlist. Check the stream
before changing either: `swift run api-explorer streams <videoId>`.

YouTube lists the manifest this needs for only some videos (2026-12-03), so most videos answer
"YouTube offers no stream of this video that Apple Watch can play." for now, and Play on iPhone is
the way to hear them.

On 2026-12-13 the IOS client's answer had `hlsManifestUrl` for 1 of 10 well-known videos and for
neither of two videos picked from the Watch's own lists, on the Watch and from the Mac alike: the
others carry only `serverAbrStreamingUrl`, YouTube's own
streaming protocol (SABR), which `AVPlayer` can't open. Nothing in the request changed that: with
or without a visitor ID, client versions 20.10.4 to 21.40.3 (19.45.4 gets HTTP 400), `hl` en, de,
be or uk. The plain files are no way around it: the sound-only files, and the 360p file with
picture and sound that `android_vr` lists, serve their first megabyte or two and then answer 403,
as on the iPhone ([ADR-0078](adr/0078-iphone-ipad-and-apple-watch.md)). `streams` takes
`--no-visitor`, `--hl`, `--client-version` and `--brief` (one request per video) to check again.

`WatchPlayer` shows why a video didn't play: no stream, no audio output (the Watch's speaker can't
play long-form audio while it charges, and older models can't use it at all), YouTube out of reach
or refusing, or the stream failing. The log names the output the sound went to.

## The iPhone–Watch link

`Sources/SpectoMobileShared/Link` defines the messages. The iPhone's `WatchLink` pushes a
`LinkedSession` (cookies, brand account, language) as the application context; the Watch's
`PhoneLink` receives it and can ask for it again or ask the iPhone to play a video. Bump
`SpectoLink.protocolVersion` when a message changes shape: each side ignores versions it doesn't
know. The link's tests are `Tests/SpectoLinkTests` and run with `swift test`.

Never log or print a `LinkedSession`: it is the user's Google session.

Play on iPhone is answered twice. The iPhone acknowledges the request the moment it arrives
(`SpectoLink.playAcknowledgement`), and the Watch says "Asking your iPhone…". Once the iPhone
knows what came of it (`SpectoLink.PlayOutcome`), it sends that as a message of its own, or queues
it with `transferUserInfo` when the Watch can't be reached, and the Watch says it:

- `playing`: the video started within `WatchPlayRequest.startWait` (10 s).
- `waiting`: Specto was off screen and the video didn't start. It waits in the defaults
  (`WaitingVideo`, for 30 minutes) and plays when Specto is next on screen.
- `failed`: Specto was on screen and the video didn't start; its page says why.

With Specto off screen, the video tries the own player first, even when the setting has it off or
the video is a song (`MobilePlaybackController.preferringOwnPlayer`): iOS doesn't let the web
player start a sound off screen. It lets the own player do so only sometimes, as a rule when
Specto was the last to play, and `PlaybackSession` logs a refusal. A video YouTube has no stream
for goes to the web player and waits.

What carries out the request is set up as the app starts (`WatchPlayRequest.connect`, from
`SpectoMobileApp.init`), not with the window. When Specto isn't running, the Watch's request
launches it in the background, and the request is handled before any window's `.task` runs. On
2026-12-14 iOS made Specto's window in the background too, but its `.task` came a tenth of a
second after the request. Until then the handler was set there, and such a request always waited.

That day, with Specto swiped away on the iPhone and the iPhone locked, one tap on the Watch
launched Specto in the background. The own player found the stream in 0.6 s, iOS let it take
the sound (the audio session became active and the player played), and the Watch heard
`playing` about a second after the tap. So iOS wakes an app the viewer swiped away for
WatchConnectivity, and a cold background launch may start a sound.

The Watch says "Can't reach your iPhone" only when the request didn't go. When the iPhone got it
but its answer was lost (WatchConnectivity's `messageReplyTimedOut` or `messageReplyFailed`), or
no outcome came within 25 s of the acknowledgement, the Watch says "Sent to your iPhone.", and an
outcome that comes later still replaces it.

Before 2026-12-13 the iPhone answered at once, whether or not anything played, so the Watch took
an iPhone in a pocket for one that played. The first fix held the answer until the iPhone knew the
outcome. On a locked iPhone that was ten seconds, and the Watch said "Can't reach your iPhone"
although the request had arrived. Until 2026-12-14 the video always waited when Specto wasn't
running on the iPhone.

## The icon

The iPhone, iPad and Watch apps take the Mac's `Sources/Specto/Resources/AppIcon.icon`. The Watch
shows an app's icon as a circle, so the file lists watchOS under `circles` in
`supported-platforms`, and on watchOS alone both of its groups are scaled by 1.1
(`position-specializations`): at their own size Icon Composer draws the layers short of the
circle, which is then cut flat on four sides. The Mac's and the iPhone's icon come out as they
were. Icon Composer's `ictool` draws the icon as each platform shows it, which is how to check a
change:

```bash
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" \
  Sources/Specto/Resources/AppIcon.icon --export-image --output-file watch.png \
  --platform watchOS --rendition Default --width 1024 --height 1024 --scale 1
```

## Strings

Mobile strings are in `Sources/Specto/Resources/Localizable.xcstrings` with the Mac's, and follow
the same rules (`AGENTS.md`, Localization): every language, the `.lproj` mirrors in the same
change, Belarusian in `be` only. Reuse an existing key when one says the same thing.
