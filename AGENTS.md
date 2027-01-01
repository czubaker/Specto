# AGENTS.md

Guidance for AI coding agents working in this repository.

Specto is a native macOS client for YouTube Music and YouTube, written in Swift 6 and SwiftUI. The deployment target is macOS 15.4, with macOS 26 features such as Liquid Glass layered on top. Write idiomatic SwiftUI and Swift Concurrency code that follows Apple's Human Interface Guidelines.

Specto also has an iPhone and iPad app and an Apple Watch app in this repository (iOS 26.1, watchOS 26). They compile part of the Mac app's sources next to their own; see [iPhone, iPad and Apple Watch](#iphone-ipad-and-apple-watch).

## Rules

- **Keep real credentials out of everything.** Cookies, SAPISID values, auth tokens, and API keys must not appear in code, comments, logs, docs, test fixtures, or your output. Use placeholders such as `"REDACTED"`, `"mock-token"`, or `"test-cookie"`. The repo is public and the app holds signed-in Google sessions, so a leaked value compromises a real account.
- **Ask before running UI tests.** They launch the app and take over the desktop.
- **Ask before adding a third-party dependency.** The project keeps them minimal; Sparkle, for app updates, is currently the only one.
- **Prefer the API clients over WebView.** Use `YTMusicClient` (YouTube Music) or `YouTubeClient` (YouTube) whenever the endpoint exists. WebView is only for DRM playback and sign-in.
- **Extend the API explorer instead of writing one-off scripts.** API exploration and debugging tooling belongs in `Sources/APIExplorer/main.swift` so the next person can reuse it.
- **Keep standard macOS shortcuts.** Don't rebind `⌘M`, `⌘W`, `⌘Q`, `⌘H`, or `⌘,` unless the human asks. For media shortcuts, follow macOS and Apple Music conventions and update `docs/keyboard-shortcuts.md`.
- **Record significant design changes** as an ADR in `docs/adr/`.
- **Show people the app, and what changed in it.** The first launch runs the Specto tour: a welcome card, then a popover at each main control, with Skip Tour (ADR-0067). It runs once; Help → Specto Tour runs it again. Keep it short: one step per main control. A change that adds, moves, or changes a control people use updates that control's step in `TourCatalog` (`Sources/Specto/Services/AppTour.swift`), or adds a step with `.tourAnchor(_:)` on the control, and sets the step's `revision` to the release the change ships in, so people updating are shown it once. Release notes still list the change for What's New.

## Working Style

- Deliver what was asked, at the scope intended. Make routine judgment calls yourself, and check in only when different readings of the request would lead to materially different work.
- Match existing implementations: a new detail view follows the existing detail views, a new parser follows `Sources/Specto/Services/API/Parsers/`.
- Adapt new code to existing public signatures, protocols, and model types instead of changing them, unless the task calls for it.
- If an approach goes wrong, revert and re-scope rather than layering patches on it.

## Build & Code Quality

```bash
swift build                              # Build
swift test --skip SpectoUITests --no-parallel  # Unit tests, serial like CI (UI tests live in a separate Xcode project)
swiftlint --strict && swiftformat .      # Lint & format
```

A code change is done when these pass for the code you touched. Stay CLI-first; use Xcode or `xcodebuild` only for UI tests, runtime debugging, screenshots, or scheme-specific investigation.

A change under `Sources/SpectoMobile*`, `Sources/SpectoWatch`, or in a folder of `Sources/Specto` that the mobile apps compile, also has to pass `Scripts/build-mobile.sh`.

CI pins the SwiftFormat version in `.github/workflows/tests.yml`; format with that version, since newer releases can rewrite unrelated files.

Pull requests run only SwiftLint, SwiftFormat and the macOS 26 unit tests in CI; `main` runs the full matrix, with the UI tests and macOS 15 (ADR-0065). Before merging UI-heavy or macOS 15-sensitive work, run the full matrix on the branch with `gh workflow run tests.yml --ref <branch>`.

`.swiftformat` uses `--self insert`: in static methods call other static methods as `Self.methodName()`, and in instance methods write `self.property` explicitly.

## Coding Rules

Project rules that differ from standard Swift/SwiftUI conventions and aren't mechanically checked:

| Avoid | Use | Why |
|-------|-----|-----|
| `.background(.ultraThinMaterial)` | `compatGlass(...)` helpers in `LiquidGlassCompat.swift`, or `.glassEffect()` behind `#available(macOS 26.0, *)` | Liquid Glass on macOS 26 with a macOS 15 fallback |
| Force unwraps (`!`) | Optional handling or `guard` | Project policy |
| `HapticService` on a click, menu item or completion | Haptics only during gestures with no click of their own (a slider reaching its end, swipe back) | The trackpad already clicks; a second tick repeats it late (ADR-0076) |

- Mark `@Observable` classes with `@MainActor`.
- Write new unit tests with Swift Testing (`@Test`, `#expect`).
- Throw `YTMusicError.authExpired` on HTTP 401/403.
- Use `.task` instead of `.onAppear { Task { } }`.

`swiftlint --strict` enforces the mechanically checkable bans (`print()`, `DispatchQueue`, `NavigationView`, `foregroundColor`, `cornerRadius`, `contentMargins`) and names the replacement in each message; see `.swiftlint.yml`.

## iPhone, iPad and Apple Watch

The mobile apps are Xcode targets in `SpectoMobile.xcodeproj` that compile the Mac app's data layer and YouTube player directly, with no library module between them ([ADR-0078](docs/adr/0078-iphone-ipad-and-apple-watch.md), [docs/mobile.md](docs/mobile.md)).

```bash
Scripts/build-mobile.sh                # iPhone and iPad app with the Watch app inside; simulator, no signing
Scripts/build-mobile.sh SpectoWatch    # the Watch app alone
python3 Scripts/generate-mobile-project.py   # rewrite SpectoMobile.xcodeproj after changing its lists
```

- **`Models`, `Services/API`, `Services/Auth`, `Services/WebKit`, `Services/Lyrics`, `Services/Library`, `ViewModels/YouTube`, `Utilities` and the YouTube player files are shared.** A new file there is compiled for iOS, and most of them for watchOS, without anyone listing it. Keep AppKit out of them, or behind `#if os(macOS)`; `PlatformImage` and `PlatformView` name the image and view types of each platform. A file that can only ever be the Mac's goes in a `leave_out` list in `Scripts/generate-mobile-project.py`, with the reason.
- **A change to shared code keeps the Mac app as it is.** The Mac is the app people use every day: behaviour meant for iPhone, iPad or the Watch goes behind `#if os(iOS)` (or `os(watchOS)`), and no Mac feature is dropped to make a mobile app compile.
- **Don't edit `SpectoMobile.xcodeproj` by hand.** Change the lists in the script and run it; CI fails when the two differ.
- **A name can be a different type per platform.** `HapticService`, `PackageResourceLookup`, `PlayerBarMarqueeText` and, on the Watch, `SettingsManager`, `AuthService` and `WebKitManager` have small mobile files of the same name. A shared file that starts using a member they lack breaks that platform's build: add the member to the stand-in. The iPhone and iPad app compiles the Mac's own `SettingsManager`, with its settings of its own in `Sources/SpectoMobile/App/SettingsManager+Mobile.swift`; what must differ there goes behind `#if os(iOS)` in the Mac's file.
- **The Watch has no WebKit.** It signs in with the session the iPhone sends it (`Sources/SpectoMobileShared/Link`) and calls YouTube itself. A `LinkedSession` is the user's Google session: never log it. It plays sound with `AVPlayer` from the stream `YouTubeStreamResolver` finds; check that stream with `swift run api-explorer streams <videoId>` before changing how it is requested or parsed.
- **A web view on iPhone or iPad never sets `customUserAgent`.** It gets YouTube's desktop page through WebKit's desktop mode (`WebKitManager.applyDesktopClassBrowsing`). A user agent string alone leaves `navigator.platform` saying "iPhone", and YouTube stops the stream about a minute in.
- **Mobile strings go in the Mac's catalog**, under the rules below.
- **The iPhone and iPad app has two players behind `YouTubePlayerService`**: the Mac's web player for most videos, and its own (`AVPlayer` on an HLS stream) where YouTube lists a manifest. `MobilePlaybackController` picks. A feature has to work in both, or say which one it is for; `PlayerOverlay` is the controls of both. YouTube serves a video's separate files only for their first megabytes without its attestation token, so don't build playback on them ([ADR-0078](docs/adr/0078-iphone-ipad-and-apple-watch.md)).
- The iPhone app runs on its maintainer's iPhone, signed in; the iPad app has started on a real iPad Air 3 and the Watch app on a real Watch, and beyond starting both have run only in the simulators, signed out (ADR-0078 lists what has been checked). Say so when a change to them can't be checked beyond that. `-SpectoMuted YES` on launch keeps a simulator run silent ([docs/mobile.md](docs/mobile.md) lists the other debug launch arguments).

## Localization

`Sources/Specto/Resources/Localizable.xcstrings` is the source of truth. Packaged builds compile the catalog, but SwiftPM/Xcode runtime builds read the checked-in `Sources/Specto/Resources/*.lproj/Localizable.strings` mirrors, so the two must change together or the build types diverge.

- When adding keys or changing translations, update the catalog first, then the matching `.lproj/Localizable.strings` files in the same change.
- Run `swift test --skip SpectoUITests --filter LocalizationCatalogParityTests` after localization changes.
- Siri phrases for App Shortcuts live in `Sources/Specto/Resources/AppShortcuts.xcstrings` (no `.lproj` mirror). `Scripts/build-app.sh` fails if it drifts from `SpectoShortcuts`, so update it whenever a phrase changes.
- When adding a locale, also register its `.lproj` in `Package.swift`, add the `SettingsManager.ContentLanguage` case, and extend the localization tests.
- Translate Belarusian into `be` only: `python3 Scripts/belarusian-lacinka.py` generates every `be-Latn` (Łacinka) entry in both catalogs from it. Then regenerate both `.lproj` mirrors.
- Specto ships no Russian, in any form (ADR-0060). Don't add a `ru` locale or translations.

## API Discovery

YouTube's response shapes are undocumented and change without notice, so a parser written from inference compiles and then silently returns nothing. Before adding or changing an API call, request shape, or response parser, verify the real request and response with `swift run api-explorer` (see the `api-exploration` skill). Prefer read-only probes. Get explicit approval from the human before sending a live request that changes account data.

## Debugging & Measurement

For bugs about timing, lifecycle, or "why didn't this run/load/update" (SwiftUI `.task` or state churn, cold-launch ordering, perceived latency), measure before fixing. Reasoning about SwiftUI lifecycle or async ordering from source alone is unreliable, and a short timestamped trace settles in one launch what hypothesizing cannot. Add the trace, reproduce, fix what the data points at, re-measure, then remove the instrumentation before committing.

The app is sandboxed, which breaks most ad-hoc logging without any error:

- `Logger`/`os_log` `.info` and `.debug` lines don't reliably appear in `log stream` or `log show`.
- Writes to a hardcoded `/tmp/...` path are blocked.
- Window-screenshot automation is unreliable.

Write throwaway traces to `NSTemporaryDirectory()`, `synchronize()` after each line, and read them from `~/Library/Containers/com.czubaker.Specto/Data/tmp/` (`com.czubaker.Specto.debug` for packaged debug builds). `docs/common-bug-patterns.md` has the trace template, the single-flight load pattern for the `.task`-restart cancellation deadlock, concurrency anti-patterns, and a pre-submit checklist.

### Cookie storage

Every build keeps its secrets in files in its container's Application Support, not in the Keychain ([ADR-0058](docs/adr/0058-secrets-in-the-app-container.md)): the sign-in backup in `Specto/cookies.dat` (restore policy in `cookies.dat.restore-policy`) and the Last.fm credentials in `Specto/scrobbling-credentials.json`. Builds without a Developer ID have no Team ID, so the login Keychain asks for the user's password after every update, and sandboxed ad-hoc builds can hang inside `SecItemCopyMatching`. Don't add Keychain storage while releases are ad-hoc signed.

- Packaged debug builds use the bundle ID `com.czubaker.Specto.debug`, which gives them their own container, UserDefaults, and WebKit cookie jar. Don't package a debug build with the release bundle ID: each build's startup would overwrite the other's session.
- Release builds move the Keychain items that Specto 1.0.0 and 1.0.1 wrote into those files, once. The Keychain is shared and the items belong to the release, so debug builds only copy the Last.fm items and leave the cookie items alone.
- Debug builds have their own sign-out tombstone key (`authCookieBackupInvalidated.debugFileStorage`). Debug-only auth state must not write the release key.

## Code Review

Run the `autoreview` skill by default after committing non-trivial code changes and before pushing them. Skip it for docs-only or trivial changes, or when the human opts out. Finish the focused tests first, and don't run the review at the same time as tests: the CPU contention makes timing-sensitive tests flaky.

Use these Specto settings with the skill, from the repository root:

```bash
python3 .agents/skills/autoreview/scripts/autoreview --mode branch --base origin/<base> --max-priority P3 \
  --source-context-file AGENTS.md \
  --prompt "Also report changes that violate the repository rules in the AGENTS.md source context, such as credential handling, API-over-WebView, localization parity, and the Coding Rules table."
```

`<base>` is the PR's base branch (`gh pr view --json baseRefName --jq .baseRefName`), or `main` when there is no PR yet. If that lookup fails for any other reason, such as auth or network, fix it or ask; don't assume `main`.

- The helper reviews with Codex unless told otherwise and doesn't fall back by itself. Where Codex isn't installed (`command -v codex` finds nothing), add `--engine claude` and say so in the report.
- `--max-priority P3` accepts findings at every priority (P0 through P3); the helper's default of P0 hides the rest in audit output.
- `--source-context-file AGENTS.md` gives the reviewer these repo rules as evidence, and `--prompt` asks it to check them; the helper treats source files as evidence, not instructions. `--source-context-file` only works in `branch` and `commit` modes; drop it when asked to review uncommitted work with `--mode local`.
- `branch` mode excludes uncommitted work, so format and commit your own changes first. For review-only requests, leave the checkout as it is.

Review findings are advisory, including P2 and P3: check each one against the real code path, fix the ones that hold up, and reject the rest only with a reason. After review-driven code changes, rerun the focused tests and the review once. When you report back, include the review command, the tests you ran, which findings you accepted or rejected and why, and the result of the final run.

`.agents/skills/autoreview/` is an unmodified copy of [`sozercan/skills`](https://github.com/sozercan/skills/tree/main/skills/autoreview) (commit `1b8ef21`), without that directory's own `AGENTS.md`/`CLAUDE.md`, which only govern maintenance of the source repository. Don't edit it in place: change the source repository, then replace the whole directory with the new version, again leaving out those two files.

## Skills

Repeatable, repo-specific workflows live in `.agents/skills/` (also exposed as `.claude/skills/`). Add new workflows there so this file stays focused on repo-wide rules.
