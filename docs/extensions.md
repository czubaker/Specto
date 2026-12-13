# Extensions

Specto can load browser extensions that work with Safari/WebKit. No extensions are included by default, so you choose what to add.

## Addons

**Settings → Extensions → Addons** installs a few extensions with one click:

| Addon | What it does | Comes from |
|---|---|---|
| uBlock Origin Lite | Blocks ads and trackers (uBlock filters, EasyList, EasyPrivacy) in the video player | [uBlockOrigin/uBOL-home](https://github.com/uBlockOrigin/uBOL-home/releases) |
| SponsorBlock | Skips sponsors and other segments the community marked | [ajayyy/SponsorBlock](https://github.com/ajayyy/SponsorBlock/releases) |

Nothing of an addon ships with Specto. **Install** downloads the project's latest
Safari build from its GitHub releases, accepts it only at the size and SHA-256
digest the release lists, and then asks you to review what it can access, as
for any extension. It loads at the next launch. **Remove** deletes its files and
the data it stored; with nothing else added, Specto's extension storage is gone
too.

An installed addon keeps itself up to date: once a day Specto asks the project on
GitHub for a new release, downloads and verifies it like an install, and uses it
from the next time the app starts. If a new release asks for other access than you
approved, it waits for your review in Settings and the approved version keeps
running. **Update Automatically** in Settings turns this off; then removing an
addon and installing it again is how it gets a newer release.

Addons work inside the video player: SponsorBlock skips in the player, but its
segments don't show on Specto's own progress bar.

## Managing Extensions

Open **Settings** (⌘,) and navigate to the **Extensions** tab.

### Adding an Extension

1. Click the **+** button in the Extensions tab header.
2. Choose the extension folder that contains `manifest.json`.
3. Specto adds the extension to the list.
4. Restart Specto to load it.

> **Compatibility:** Use a Safari/WebKit version of an extension when one is available. Chrome versions can sometimes work, but not always.

### Installing Common Extensions

Specto adds extension **folders**. It cannot install directly from the Safari App Store, Chrome Web Store, or a downloaded extension package. You need to choose a folder that contains a file named `manifest.json`.

Only use extensions from sources you trust.

#### Best option: use a Safari/WebKit version

If the extension offers a Safari/WebKit download, use that first. Download it, unzip it if needed, then add the folder that contains `manifest.json` in **Settings → Extensions**.

Useful official release pages:

- uBlock Origin Lite: <https://github.com/uBlockOrigin/uBOL-home/releases>
- SponsorBlock: <https://github.com/ajayyy/SponsorBlock/releases>

> **Note:** Safari extensions from the Mac App Store are usually installed as apps. Specto cannot add those apps directly. Specto needs the extension folder itself.

#### Fallback: copy the extension from Chrome, Edge, or Brave

Use this if you cannot find a Safari/WebKit version.

1. Install the extension in Chrome, Edge, or Brave:
   - [uBlock Origin Lite](https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh)
   - [SponsorBlock for YouTube](https://chromewebstore.google.com/detail/sponsorblock-for-youtube/mnjggcdmjocbbbhaepdhchncahnbgone)
2. Find the browser profile folder:
   - Chrome: open `chrome://version` and copy **Profile Path**. It is usually `~/Library/Application Support/Google/Chrome/Default`.
   - Microsoft Edge: usually `~/Library/Application Support/Microsoft Edge/Default`.
   - Brave: usually `~/Library/Application Support/BraveSoftware/Brave-Browser/Default`.
3. In Finder, choose **Go → Go to Folder…** and open the extension folder:

   ```text
   <Profile Path>/Extensions/<extension-id>/
   ```

   Use these extension IDs:

   | Extension | ID |
   |---|---|
   | uBlock Origin Lite | `ddkjiahejlhfcafbddmgiahcphecmpfh` |
   | SponsorBlock | `mnjggcdmjocbbbhaepdhchncahnbgone` |

4. Open the newest version folder inside it. The folder name usually looks like `2026.1.1.0_0` or similar.
5. Make sure that folder contains `manifest.json`.
6. In Specto, open **Settings → Extensions**, click **+**, and choose that version folder.
7. Restart Specto when prompted.

> **Tip:** If Specto shows a version number instead of the extension name, copy that version folder somewhere else, rename the copy to something readable like `uBlock Origin Lite`, then add the renamed copy to Specto.

### What to expect

- Extensions only affect Specto. They do not change Safari, Chrome, or other browsers.
- YouTube extensions usually affect the YouTube video player. They may not affect YouTube Music unless the extension supports `music.youtube.com`.
- If an extension does not work, try a Safari/WebKit version if one exists.
- Specto copies the folder you choose. If the extension updates later, remove it from Specto and add the newer version folder.

### Enabling / Disabling an Extension

Toggle the switch next to any extension. The change takes effect after a restart.

### Removing an Extension

Click the **trash** icon next to any extension, then restart Specto.

## Behind the Scenes

- Specto keeps its extension list in `~/Library/Application Support/Specto/extensions.json`.
- When you add an extension, Specto copies that folder into `~/Library/Application Support/Specto/ManagedExtensions/`.
- Specto loads enabled extensions when the app starts.
- Extensions run inside Specto's YouTube and YouTube Music web players.
- An extension runs under Safari's scheme, `safari-web-extension://`, so an extension made for
  Safari knows it is running in WebKit. Its address is new every time Specto starts.
- WebKit prepares uBlock Origin Lite's blocking rules once, after the add-on is installed or
  updated, which can take up to a minute. After that they are ready as soon as Specto starts.
- If Specto is closed while those rules are being prepared, WebKit leaves an unfinished file of
  up to 121 MB in the extension's storage. Specto removes such files the next time it starts,
  once they are an hour old.

## Troubleshooting

- **Manifest not found:** Make sure you selected the folder that contains `manifest.json`.
- **Extension not loading:** Restart Specto after adding or enabling it.
- **Extension updates not appearing:** Remove the extension from Specto, then add the newer version folder.
- **Still stuck:** Open Console.app and filter by `com.czubaker.Specto`, then look for `Extensions` or `WebKit` messages.

## Architecture

See [ADR 0014](adr/0014-extensions.md) for the full architectural decision record.
