# ADR-0086: Downloads on iPhone and iPad

## Status

Accepted on 2026-12-24, at the user's word: videos to watch without a connection. Seen working the same day in an iPhone Air simulator (iOS 27.2, signed out): a 19-minute video at 720p downloaded in 86 seconds as one MP4 file of 41.8 MB, the Downloads list showed it, and Specto's own player played it from the file. On the Mac the API explorer (`swift run api-explorer download <videoId>`) makes the same file, and one at 1080p in 86 seconds, 103 MB. On an iPhone Air (iOS 27.2.1, signed in) a short video downloaded the same day, and in the simulator a downloaded video played with the app's requests made to fail. Not yet seen in Airplane Mode on a device; see "Not checked" below.

## Context

- The iPhone and iPad app plays only with a connection.
- A download has been turned down for the Mac before: it would have meant shipping or requiring `yt-dlp`, a dependency of a size and upkeep the project does not want.
- YouTube gives no file to download. Probed again on 2026-12-24 ([API discovery](../api-discovery.md#what-a-watch-page-appends-2026-12-24)):
  - The `IOS` client lists an HLS manifest for about one video in ten (ADR-0078).
  - The plain files of the `IOS` and `ANDROID_VR` clients serve their first megabytes and then answer 403 without YouTube's attestation token.
  - The watch page, in a web view that presents itself as Safari, is given no manifest and no file URLs at all: only `serverAbrStreamingUrl`, YouTube's own streaming protocol, which its player speaks with a token the page makes.
- That player does play every video in a web view, which is how the Mac plays everything (ADR-0001). It hands what it fetched to the system's decoder through Media Source Extensions, as MP4 fragments.

## Decision

- **A download is what YouTube's own player fetched.** A web view nobody sees loads the video's watch page and plays it, muted. A script that runs before the page's own (`VideoCaptureScript`) copies every piece the player appends to a source buffer to the app, which writes the picture and the sound to a file each (`MediaCaptureAssembler`) and, at the end, makes one ordinary MP4 of the two without encoding anything again (`CapturedVideoMuxer`, an `AVAssetExportSession` passthrough). No third-party code, and nothing of YouTube's protocol is reimplemented: only the web standard the player ends in.
- **The player is led forward.** A few times a second the playhead is put at the end of what is buffered, so the player fetches on. How fast is up to YouTube's server, which makes the player wait between requests; it sends more at a time to a player set to twice the speed, so this one is. Measured on the Mac on 2026-12-25: 18 to 19 times the video's own pace over 45 seconds, where the same videos came at 10 to 15 times without it. It is never let reach the end, where the page would go on to another video.
- **H.264 and AAC, up to 1080p.** The script tells the page that nothing else can be decoded, so the player picks the formats `AVPlayer` opens from a file on every device. YouTube has H.264 up to 1080p. The quality is given to the player as the viewer's preferred one for that page alone; the stored preference of the app's real player is not touched.
- **The quality is chosen for each video, with the size in sight.** Download asks which quality before it starts (`DownloadQualitySheet`): every one the video has, from 1080p to 144p, with about how large the file will be. The viewer asked for this on 2026-12-25: a video to watch and a two-hour one to listen to want different ones. The sizes are what YouTube states for its files, asked for the way Specto's own player asks for a stream (`YouTubeStreamResolver`, signed out), and hold within half a percent. Where YouTube doesn't say (a video that needs the account, no connection), the qualities are listed without sizes. The choice is kept with the video, so Try Again asks for the same one. The setting that came first (Download Quality, one for all videos) is gone.
- **What arrives is checked, not trusted.** Each stream with its own first boxes is kept apart (an advertisement, or seconds in another quality, would be one), a fragment that comes twice is kept once, and a download is finished only when one picture stream and one sound stream reach from the start to the video's end without a break. The pair taken is the one that ends where the video does, not the longest: an advertisement can be longer than the video after it. Anything less fails the download, which can be tried again.
- **The first boxes are rewritten.** YouTube states the video's whole length in them, and the system's reader adds the fragments to that: a file read twice as long as it was. The stated lengths are set to zero (`MP4InitPatcher`).
- **In the account's store.** The page loads in the store the app's web player uses, so a signed-in viewer downloads as themselves: without ads where the account has none, and with the videos only the account may watch. A download therefore reaches the account's watch history, as watching the video would.
- **One at a time, while the app is open.** A web view's page stops when the app leaves the screen. Downloads wait in line, the screen stays awake while one runs, the half minute the system gives on leaving is asked for, and a download the app's end cut off starts again from its beginning at the next launch. Off screen a download holds, with no patience running out, and goes on when the app is back. When YouTube can't be reached at all, the video and the ones behind it wait ("No Connection" in the list) until the app is next opened or brought back, or the viewer taps one. Nothing starts with less than 200 MB free, and a device without room for the file says so.
- **A downloaded video plays from its file.** `MobilePlaybackController` hands the file to Specto's own player before it asks YouTube for anything, whichever player the settings name, so the video's page, the mini player, Picture in Picture and the lock screen work as for any video the own player plays. Without a connection the page shows the video and what the list kept (title, channel), and its other parts say they could not load. A downloaded video opened again goes on from where it was left (the app keeps the place itself: YouTube's can't be asked for without a connection), it opens on the video's page in YouTube Music too, and a file that stops is opened once more before the video is asked of YouTube.
- **Where it is.** Download is a symbol on the video page's row of actions and an item of the long-press menu of the iPhone's video cards; Downloads is under You and in Settings, which is where a window with the Mac's player bar finds it; the files are in `Application Support/Specto/Downloads`, a folder per video, left out of backups.
- **A module of its own.** `Sources/SpectoDownloadCore` holds everything that isn't the iPhone's screens. The iPhone and iPad app compiles the folder; SwiftPM builds it as a module for the API explorer, whose `download` command runs the same code on the Mac, and for its unit tests.
- **Not on the Mac, not on the Watch.** The Mac app is as it was; the reason it had no download (a dependency) is gone, and the module would serve it, but nobody asked. The Watch has no web view.

## Consequences

- A download is as fragile as the page: when YouTube changes its player, `swift run api-explorer download <videoId>` says so on the Mac before anybody is on a plane. `page-streams <videoId>` shows what the player is given and appends.
- Nothing above 1080p, no HDR, no captions, no chapters, no SponsorBlock in a downloaded file's playback beyond what the page still loads with a connection.
- A long video needs the app open for minutes: at seventeen times its pace, two hours take about seven minutes. A lower quality saves room, not time, on any but a slow connection. It saves less room than one would think, too: the sound is the same at every quality, 58 MB an hour.
- An advertisement plays out at its own pace, with the download waiting. Signed out, a video with several of them takes minutes longer.
- A download plays the video on a page, so YouTube counts a view, and an account's history gets the video.
- Downloading what YouTube offers only for streaming is against its terms of service, as with any downloader. Nothing is shared or served from the device: the files are the viewer's own copy, in the app's own container.

## Not checked

Checked on 2026-12-24 with Xcode 27.2: `Scripts/build-mobile.sh`, `swift build`, the Mac app's unit tests with the download module's own (24), SwiftFormat 0.63.1 and SwiftLint 0.65.1.

In an iPhone Air simulator on iOS 27.2, signed out:

- **Downloads started by launch argument** (`-SpectoDownload <videoId>`): a 19-second video (9 seconds to fetch), a 19-minute one at 720p (86 seconds, 41.8 MB), a 10-minute one at 360p (43 seconds, 12.4 MB), and, with the fixes listed below in, a 12-minute one at 720p (75 seconds, 31.8 MB). The first two were then opened and played from their files in the own player ("Own player: playing the downloaded file", the position going up a second a second), as was a fourth, downloaded by hand.
- **By hand**, pressed in the simulator's window: Download on a video's page, the same button during the download (Cancel Download) and after it (Remove Download), the list from You and from Settings, a row opening its video, the swipe that removes a row, and Try Again on a download YouTube refused (a video ID that does not exist: "This video is unavailable" under the title).
- **Interrupted.** A download removed part-way stopped, left the list and left no folder; one whose app was killed part-way started over at the next launch and finished.
- **Without a connection, as the app can be made to be** (`-SpectoOffline YES`, which fails every request of the app and of its web views; the Mac's network stayed on). A downloaded video opened and played, its page saying "Connection Error" where the details would be; opened again, it went on from the 50th second, where it had been left; a download asked for then was listed as "No Connection", and started by itself and finished at the next launch with the network back.
- **The ring** around the Download symbol of a video's page, part-way through a download.

On an iPhone Air on iOS 27.2.1, signed in: the app, installed with `Scripts/install-device.sh`, downloaded the 19-second video by launch argument (240p, which is all that video has; 741,874 bytes). The file, copied to the Mac, has its picture and its sound: sound that can be heard in 19 of its 20 seconds, as the simulator's 19-minute file has in 1,117 of 1,120.

On 2026-12-25, with the choice of quality:

- **The sheet**, opened by Download on a video's page in the simulator: six qualities for a two-hour video, 340.6 MB at 1080p to 125.1 MB at 144p. 360p pressed for another video ("≈ 11.8 MB") made a file of 360p and 11.84 MB.
- **An advertisement** in the middle of a video, on the Mac, signed out: the download waited about a minute and went on.
- **A two-hour video at 144p**, in the simulator, signed out: 1 h 56 min in 6 minutes 56 seconds (17 times its pace, with the unit tests running beside it), 124.7 MB where the sheet says 125.1.

Two things the pass by hand found and this change fixes: a video downloaded again from a page opened out of the list lost its picture (the page's picture was the file of the download just removed), and the swipe's Remove took the app's accent color instead of red.

Two readings of the code, for what breaks on a device and for what breaks without a connection, found the following, fixed in this change. Only the ones marked have been seen working; the rest are as written and compiled:

- A download off screen for a minute failed as stalled, and so did every download behind it. It now holds (seen: no).
- An advertisement longer than the video it comes before could be taken for the video (a unit test).
- A download removed while its file was being made, and asked for again, could be marked by the run that was ending (seen: the cancel run of the simulator, which stops earlier than that).
- A device without room lost a finished capture and said to check the connection. It now says so (a unit test for telling the failure apart; no device has been filled).
- Downloads that waited were all marked failed at a launch without a connection (seen: they wait).
- A file that stopped once was never opened from the file again until another video had been started (seen: no).
- A downloaded video started from its beginning every time (seen: it goes on).
- In YouTube Music a downloaded video opened under a cover (seen: no).
- One entry of the list that a build could not read emptied the list (a unit test).

Not checked:

- **A device without a connection.** The app's own switch is not Airplane Mode: nobody has opened a downloaded video on an iPhone in Airplane Mode.
- **A device beyond one short download.** A long video there, how fast it fetches, what a download does to the battery, leaving the app part-way and coming back, the screen locking.
- **Two controls.** Download in the long-press menu of a video card, and a row of the quality sheet as a sheet: the tool driving the simulator can press neither an item of a menu nor anything in a sheet. The same rows were pressed with the view shown over the whole screen instead, in a build made for that.
- **Signed in, beyond that one video.** Advertisements were met signed out on the Mac only (above). Not seen: a members-only video, an age-restricted one. Signed out on the Mac, one run in about fifteen was refused as a suspected bot and went through a minute later; Try Again is what the list offers for that.
- **A video without a sound track.** A download is finished only with a picture and a sound, so such a video would never finish.
- **The iPad's wide window.** The list is reached from Settings there; that window has not been opened with a download in it.
