# ADR 0014: Extensions — User-Managed Web Extensions

**Date:** 2026-04-03  
**Status:** Accepted

## Context

Kaset did not have a way to install or manage WebKit web extensions. The app already relied on WebKit for authentication and DRM playback, but users could not:
- Add their own WebKit-compatible extensions.
- Toggle extensions on or off without editing app code.
- Open extension-provided options or popup pages from the native settings UI.

## Decision

Add user-managed **Extensions**, backed by `ExtensionsManager`:

1. **Empty by default** — no extensions are pre-installed; the manager starts with an empty list.
2. **User-added only** — users select an extension directory via a macOS open panel.
3. **Copied into app storage** — Kaset clones the selected extension into `~/Library/Application Support/Kaset/ManagedExtensions/` so it can load a stable local copy.
4. **Persisted metadata** — the extension list is stored as JSON in `~/Library/Application Support/Kaset/extensions.json`, including the copied folder path plus any options or popup page metadata derived from `manifest.json`.
5. **Toggle, configure, and remove** — each extension can be enabled/disabled, removed, or opened in an options sheet from the Extensions settings tab when the extension exposes a supported page.
6. **Loaded at launch** — `WebKitManager.loadExtensions()` reads `ExtensionsManager.resolvedURLs()` and calls `WKWebExtension(resourceBaseURL:)` for each enabled entry.

A new **Extensions** tab is added to the Settings window (`ExtensionsSettingsView`). No extension is bundled or loaded automatically by the app.

## Architecture

```
ExtensionsManager (singleton, @MainActor @Observable)
  ├── extensions: [ManagedExtension]  persisted to extensions.json
  ├── resolvedURLs() -> [(id, URL)]   resolves copied extension directories
  ├── addExtension(at:)               copies files, reads manifest.json, stores metadata
  ├── removeExtension(id:)
  └── toggleExtension(id:)

WebKitManager
  ├── loadExtensions()  iterates ExtensionsManager.resolvedURLs(), loads via WKWebExtensionController
  └── KasetWebExtensionHost exposes playback WebViews as WKWebExtension tabs/windows

ExtensionsSettingsView
  └── renders manager.extensions, calls add/remove/toggle
```

### ManagedExtension model

| Field | Type | Purpose |
|---|---|---|
| `id` | String (UUID) | Stable identifier |
| `name` | String | Display name (from manifest.json or directory name) |
| `isEnabled` | Bool | Whether to load at next launch |
| `relativePath` | String | Relative path to the copied extension inside `ManagedExtensions/` |
| `optionsPath` | String? | Relative path to an extension-provided options page, when present |
| `popupPath` | String? | Relative path to an extension-provided popup page, when present |
| `localBookmark` | Data? | Optional security-scoped bookmark for the copied local folder |

### Playback WebView hosting

WebKit extension injection is not driven by `WKWebViewConfiguration.webExtensionController` alone. WebKit also asks the containing app for browser-like tabs and windows, and `WKWebExtensionTab.webView(for:)` is the seam that lets extension content injection and tab-scoped APIs resolve the target `WKWebView`. Kaset does not expose browser tabs in its product UI, so `KasetWebExtensionHost` provides a small internal tab/window model for the two long-lived playback surfaces:

- `SingletonPlayerWebView` (`music.youtube.com`) registers as the music playback tab.
- `YouTubeWatchWebView` (`www.youtube.com/watch`) registers as the YouTube video playback tab.

The host is intentionally an adapter around existing singleton playback WebViews rather than a new owner of playback lifecycle. Playback services still own loading, teardown, and navigation; the host only supplies WebKit extension tab/window identity and forwards navigation property changes.

### Reaching every player on iPhone and iPad (2026-12-03)

Two things kept a loaded extension from doing its work in the iPhone app (ADR-0078), both without any error. The fixes are for iPhone and iPad only: when the two apps' code came together (2026-12-13), the Mac kept its behaviour.

- **Signed-out playback.** A signed-out viewer's player runs in a store that keeps nothing (`AuthService.shouldUseCookieFreePlaybackDataStore`). WebKit treats a non-persistent store as private browsing and keeps an extension out of it unless its context says `hasAccessToPrivateData`: content scripts are not injected and blocking rules are not attached. On iPhone and iPad `WebKitManager` sets it for every extension it loads. The permission review already tells the user what the extension reads and changes; which of Specto's stores the page happens to live in is not something the user chose.
- **The window comes with the extensions, not with the first player.** The host used to open its window when the first playback web view registered. uBlock Origin Lite's Safari build reloads all its blocking rules the first time a window gains focus (its workaround for [webkit.org/b/300236](https://bugs.webkit.org/show_bug.cgi?id=300236)), and WebKit needs a while to take a hundred thousand rules in again: about half a minute in a simulator. Until then none of them are in force, so the first video played without the network rules. On iPhone and iPad `SpectoWebExtensionHost.presentWindow()` shows the window, empty, as soon as extensions have loaded, and that window stays when the last player goes. A page created after the reload has the rules from its first request. Under Safari's scheme (below) the reload takes the file WebKit built before, and costs a compilation only when the rules have changed.

The iPhone app first gave an extension an address that stayed, Specto's ID for it, under Safari's scheme. Since the code came together it takes the Mac's, new at every launch (below).

### Rule files WebKit never finished (2026-12-05)

WebKit compiles an extension's `declarativeNetRequest` rules into one file in the extension's storage, `DeclarativeNetRequestContentRuleList.data`: 94 to 121 MB for uBlock Origin Lite. It writes the new file beside the old one under a temporary name (`ContentRuleList` and six random characters) and renames it when it is done. A process that ends meanwhile leaves the unfinished file there, and WebKit never removes it. The debug container on the Mac this was measured on held three, 264 MB in all.

`UnfinishedRuleListFiles` removes them when `WebKitManager` starts: regular files of exactly that name, in an extension's directory under `Library/WebKit/WebExtensions`, that nothing has written to for an hour. The hour is for a second copy of the app that may be compiling right now; the file it is writing was touched moments ago. The removal runs off the main thread, beside the loading of the extensions rather than before it.

### Safari's scheme for an extension's address (2026-12-05)

`WKWebExtensionContext.baseURL` is where an extension's pages and files load from, and the origin it runs as. Left alone, WebKit makes one up for every context: `webkit-extension://` and a random identifier. Setting `uniqueIdentifier`, which Specto did, keeps the extension's storage in one place but leaves the address to WebKit (`LastSeenBaseURL` in the extension's `State.plist`).

uBlock Origin Lite tells Safari from Chrome by that scheme (`runtime.getURL('')` starting with `safari-web-extension:`). In Specto it took the host for Chrome, although the add-on Specto installs is its Safari build:

- It turned strict blocking on, which it leaves out in Safari because WebKit cannot run it ([webkit.org/b/298199](https://bugs.webkit.org/show_bug.cgi?id=298199)). Those rules are session rules: WebKit forgets them when the app quits, uBlock adds them again at every launch, and each carries the extension's address.
- It skipped what it does to get around WebKit's bugs, such as leaving `scripting.insertCSS` alone in subframes ([webkit.org/b/262491](https://bugs.webkit.org/show_bug.cgi?id=262491)).

WebKit keeps a hash of the rules it compiled (`LastLoadedDeclarativeNetRequestHash`) and takes the file again only when the rules at hand hash the same. With session rules that came and went they never did. Measured on a Mac (macOS 27.2, uBlock Origin Lite 2026.1127.1828, the debug app launched hidden), every launch compiled twice: the rules without the session's (94 MB), then with them (121 MB), and both the address and the hash were new each time.

`WebExtensionAddress` now gives every extension `safari-web-extension://` and a host made for this launch, set together with `uniqueIdentifier` before the context loads. WebKit takes such an address only after `WKWebExtension.MatchPattern.registerCustomURLScheme` has registered the scheme; without that, setting it stops the app.

Two variants were measured, three launches each:

| Address | First launch | Later launches |
|---|---|---|
| `webkit-extension://<random>/` (before) | compiled twice | compiled twice |
| `safari-web-extension://<Specto's ID for the extension>/` | compiled once (94 MB, no strict-blocking session rules); the three unfinished files removed | compiled nothing |
| `safari-web-extension://<new for each launch>/` (chosen) | compiled nothing | compiled nothing, while the address changed every time |

The address does not have to stay for the file to stay: what made the hash change was uBlock's session rules, and under Safari's scheme it adds none. The compiled file holds no address either: uBlock's redirects are stored as `"extension-path": "/web_accessible_resources/1x1.gif"` and resolved against the address the extension has when they happen.

A fixed address would cost privacy. A page can learn the address of an extension that serves it a file, as uBlock's redirect rules do, and Specto's ID for an extension is a UUID made when it is installed, so a fixed address would let a site tell one install from another across launches, also in the store that keeps no cookies. A new one at every launch tells nothing apart, as WebKit's own did.

What this changes for an extension:

- It sees Safari's scheme. Specto hosts extensions in WebKit, so an extension that asks is given the answer that fits the engine it runs in.
- Its origin is new at every launch, as before; WebKit moves the extension's local storage to it, as it did. Storage kept under `uniqueIdentifier`, such as `storage.local`, stays where it is.
- `<all_urls>` covers the scheme, as it covered `webkit-extension`.

Not measured: a launch with a visible window, where uBlock reloads its rules at the first window focus ([webkit.org/b/300236](https://bugs.webkit.org/show_bug.cgi?id=300236)). It reloads the same rules, so the hash should match; that is expected, not seen.

## Consequences

- **Positive**: Users have full control — they can install any WebKit-compatible extension, custom content scripts, privacy tools, and similar tooling.
- **Positive**: No extension is loaded by default — the app has zero implicit behavioural dependencies on a third-party codebase at runtime.
- **Positive**: Copying extensions into app storage avoids depending on the original import location remaining available.
- **Positive**: Extension options and popup pages can be surfaced through the native settings flow when available.
- **Positive**: Playback WebViews are exposed through a focused WebKit tab/window adapter, concentrating extension-hosting behaviour in one module instead of spreading `WKWebExtensionTab` protocol details across player views.
- **Negative**: Imported extensions are snapshots; if the original source folder changes, users must re-import it to pick up updates.
- **Negative**: Changes require a restart (no public unload API on `WKWebExtensionController`). The UI communicates this clearly.

## Alternatives Considered

- **Keep the app without extension support**: Rejected — users need a supported path for content scripts, privacy tools, and similar WebKit extensions.
- **Load extensions directly from the user-selected folder**: Rejected — copied local storage is more reliable than depending on ongoing access to an arbitrary external directory.
- **Reload extensions in-process without restart**: Not possible with the current `WKWebExtensionController` public API.
