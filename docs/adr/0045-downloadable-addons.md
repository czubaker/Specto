# ADR-0045: Addons downloaded on demand

## Status

Accepted

## Context

KasetPlus, a fork of Kaset, builds an ad blocker, SponsorBlock, Return
YouTube Dislike, and DeArrow into the app. Users of this fork wanted those
addons without shipping a second app, and without carrying them for
everyone who doesn't use them: an addon should arrive only when it is
turned on, and removing it should leave Kaset as it was before.

A signed, sandboxed app can't download and run native code. It can load web
extensions, which Kaset already supports (`ExtensionsManager`, loaded into
the playback web views through `WKWebExtensionController`).

## Decision

- **Addons are web extensions from their projects' official releases.**
  Settings → Extensions → Addons lists `Addon` cases: uBlock Origin Lite
  (`uBlockOrigin/uBOL-home`) and SponsorBlock (`ajayyy/SponsorBlock`). Nothing
  of them ships with Kaset; their GPL-licensed code is never distributed with
  it.
- **Install** asks GitHub's API for the latest release, takes the project's
  Safari build, and accepts the download only from `github.com` or
  `*.githubusercontent.com` over HTTPS, at the size and the SHA-256 digest
  the release lists. Kaset unpacks it itself (`AddonArchive`, with the
  Compression framework for deflated entries) into a temporary folder:
  entries come from the zip's central directory, each must match its local
  header, and an archive with no entries, links, absolute paths, or `..`
  steps is refused before anything is written. Only the checked entries
  are written, and the folder is checked again after. The folder with
  `manifest.json` goes through `ExtensionsManager.addExtension`, tagged with
  the addon and its release, and then through the same permission review as
  any extension (#589) before it loads at the next launch.
- **Remove** unloads the extension if it is running, deletes its files and
  the storage its context kept (`WKWebExtensionController.removeData`,
  matched by the managed ID), and asks for a restart if it had loaded. The
  ID stays queued (`ExtensionDataRemovalQueue`) until the next launch has
  cleared its storage again before any extension loads. Removing the last extension also
  deletes the empty list and folder.
- **Update** (added 2026-12-03). An installed addon follows its project's
  releases by itself. YouTube changes how it serves ads every few weeks and
  uBlock Origin Lite answers with new lists, so an ad blocker that is never
  updated stops blocking; nobody removes and installs an addon every week.
  Once a day (an hour after a try that failed), when the app launches or
  comes to the front, `AddonInstaller.checkForUpdatesIfDue` asks GitHub for
  each installed addon's latest release. A release other than the installed
  one is downloaded and verified exactly as an install is, and kept beside
  the installed folder (`ExtensionsManager.stageUpdate`). It takes the
  installed one's place before extensions load at the next launch
  (`applyStagedUpdates`): a running extension's files never change under it,
  and the entry keeps its ID, so its storage and its approval stay.
  - An update that asks for the same access as the user approved needs no
    new review. One that asks for anything else is not applied: the approved
    version keeps running, Settings says the update waits, and it is applied
    after its own review (`stagedUpdateReview`, `approveStagedUpdate`).
  - Settings has one switch, Update Automatically, on by default
    (`addons.updatesAutomatically`). Off, nothing is asked of GitHub.
  - The only thing GitHub learns is that some copy of the app asked for a
    project's latest release; the request carries nothing about the user.
- Addon entries list under Addons, not under Installed Extensions.
- Return YouTube Dislike and DeArrow are not addons here: they change the
  YouTube page, which Kaset hides behind its native views, so as extensions
  they would do nothing visible.

## Consequences

- The app gains no third-party code or binaries; an addon's code is fetched
  from its project when the user asks for it.
- An addon updates itself from its project's releases unless the user turns
  that off; an update takes effect at the next launch.
- Addons act inside the playback web views: the ad blocker on requests the
  player makes, SponsorBlock on the player's timeline. Native lists and the
  player bar don't show SponsorBlock's segments.
- Kaset has no telemetry of its own. uBlock Origin Lite's default lists
  (uBlock filters, EasyList, EasyPrivacy) also block trackers the YouTube
  player loads.
