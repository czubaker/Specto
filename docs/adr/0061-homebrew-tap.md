# ADR-0061: Specto's own Homebrew tap

## Status

Accepted.

## Context

People install Mac apps like Specto with Homebrew. Kaset had a cask, but its tap and the release
workflow that published to it belong to Kaset's maintainer, so
[ADR-0056](0056-kaset-becomes-specto.md) removed `Casks/kaset.rb` and gave Specto none.

Homebrew installs third-party apps from a tap, a GitHub repository named `homebrew-…`. Tapping
clones that repository, and every `brew update` fetches it again. The official `homebrew/cask`
repository accepts only notable apps, after review; a tap of Specto's own needs no one's approval.

Homebrew downloads apps with the quarantine flag, so macOS stops the first launch of an app that
isn't notarized at "can't be verified", as it does for the DMG.

## Decision

- **A tap of its own, [czubaker/homebrew-tap](https://github.com/czubaker/homebrew-tap)**, holding
  only `Casks/specto.rb`. The cask could live in the Specto repository instead, but tapping it
  would clone 32 MB and 566 commits of Specto's source for every user, and fetch every new commit
  on each `brew update`. The separate tap is a few kilobytes and takes one line:
  `brew install --cask czubaker/tap/specto`. Homebrew 7 trusts a cask named in full like that, so
  no separate `brew trust` step is needed.
- **The cask clears the quarantine flag after installing** (`xattr -dr com.apple.quarantine`), as
  Kaset's cask does, so Specto opens right away. Running `brew install` from this tap already means
  trusting it. People who want macOS's check keep it by installing the DMG.
- **Sparkle updates Specto, not Homebrew.** The cask is `auto_updates`, so `brew upgrade` skips it,
  and its livecheck reads Specto's appcast, comparing the short version (`1.1.0`, not `1.1.0,4`).
- **Each release updates the cask.** `Scripts/update-homebrew-cask.sh VERSION` sets the version and
  the SHA-256 of the DMG attached to the GitHub release and pushes to the tap. Because the cask
  skips macOS's quarantine check, the script first downloads that DMG and verifies it against the
  EdDSA signature in Specto's update feed, which only the private update key can make: a DMG
  someone else attached to the release never reaches Homebrew users. It also checks the local DMG
  when it's still there. Pre-releases stay out, and an older version than the cask's needs
  `ALLOW_DOWNGRADE=1`, so a retried old release can't roll fresh installs back. `sign_update`
  verifies with the Keychain's key, so the script also checks that key is the public key pinned in
  `build-app.sh`, the one every Specto install trusts. And because Homebrew installs keep
  updating through Sparkle, the app inside the DMG has to be the version being published, carry
  the build number the feed lists for it, read the production feed, and trust that key (a release
  built with another key or feed would never see a later update).
- The cask's zap removes Specto's sandbox container and Application Scripts folder, which hold
  everything Specto stores.

## Consequences

- Specto installs with one Homebrew command, without the "can't be verified" step.
- Releasing has one more step (docs/releasing.md), and it needs push access to the tap. If it's
  missed, Homebrew installs the previous release, which Sparkle updates within a day. If a
  release's DMG is later replaced, Homebrew's checksum fails and it installs nothing.
- Whoever can write to czubaker/homebrew-tap decides what Homebrew installs, and the script's
  checks only cover changes made through it: write access to the tap stays with the maintainer,
  like the update key.
- `brew list --versions` shows the version Homebrew installed until the next `brew install`, even
  after Sparkle has updated Specto.
- `depends_on macos: :sequoia` allows macOS 15.0 to 15.3, which Specto doesn't run on (it needs
  15.4); Homebrew can't name a point release, and macOS refuses to open the app there.
