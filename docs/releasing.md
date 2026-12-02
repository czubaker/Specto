# Releasing Specto

Specto is released from a Mac with `Scripts/release.sh`, and published as a GitHub release in [czubaker/Specto](https://github.com/czubaker/Specto/releases). There is no release workflow in CI.

Specto has no Apple Developer ID, so releases are ad-hoc signed and not notarized: macOS asks people to allow the app the first time they open it.

## Versions and tags

- `version.env` holds the version that local builds get: `MARKETING_VERSION=1.0.0` and `BUILD_NUMBER=1` for the first release. `Scripts/release.sh` overrides both for the build it makes and restores the file afterwards.
- A release's tag is its plain version, without a `v`: `1.0.0`, `1.1.0-beta.1`. A version with a `-` suffix is published as a pre-release.
- The build number goes up by at least one with every release, beta or not. Sparkle compares build numbers (`sparkle:version`), not marketing versions.
- What's New reads a release's notes from GitHub by its tag, preferring the section under a `## What's New` (or `## What's Changed`) heading in the release body.

## Steps

1. Make sure `main` has everything that ships, and that the unit tests, SwiftLint and SwiftFormat pass (see `AGENTS.md`).
2. Build the DMG:

   ```bash
   Scripts/release.sh 1.0.0 1
   ```

   It builds a universal (`arm64` and `x86_64`), ad-hoc signed release app, checks it with `Scripts/verify-release-app.sh` and makes sure it has the update key and daily update checks, writes `.build/release/Specto-1.0.0.dmg`, and prints its SHA-256 and the `gh release create` command for it.
3. Push the commit the DMG was built from, write the release notes, and run the printed command, for example:

   ```bash
   gh release create 1.0.0 .build/release/Specto-1.0.0.dmg --repo czubaker/Specto \
     --target <commit> --title "Specto 1.0.0" --notes-file notes.md
   ```

4. Sign the DMG and add it to `appcast.xml` (see [Signing a release](#signing-a-release)).
5. Point the Homebrew cask at the release (see [Homebrew](#homebrew)):

   ```bash
   Scripts/update-homebrew-cask.sh 1.0.0
   ```

## Updates (Sparkle)

The app reads its update feed from `appcast.xml` on `main`:

```
https://raw.githubusercontent.com/czubaker/Specto/main/appcast.xml
```

`Scripts/build-app.sh` writes that URL into `SUFeedURL` (override with `SPECTO_SPARKLE_FEED_URL`). Release builds check it once a day (`SUEnableAutomaticChecks`, `SUScheduledCheckInterval` 86400) and show Sparkle's update window, with Install, Skip, and Remind Me Later, when a newer build is listed. `SUAllowsAutomaticUpdates` adds that window's checkbox for installing future updates without asking; it's off until someone ticks it. People can turn the daily check off, or check by hand, in Settings → General → Updates and with Specto → Check for Updates. Debug builds don't check unless they're built with `SPECTO_SPARKLE_AUTOMATIC_UPDATES=true` (`false` turns checks off for a release build).

Sparkle accepts an update only if its EdDSA signature matches `SUPublicEDKey` in the running app. Specto's public key is the default of `SPECTO_SPARKLE_PUBLIC_ED_KEY` in `Scripts/build-app.sh` (it isn't a secret), and every build since 1.0.0 ships with it. The key can't change: a build only takes updates signed with the key it shipped with.

The private key is in the maintainer's login Keychain under the Sparkle account `specto`. Keep a backup outside the repository (`.build/artifacts/sparkle/Sparkle/bin/generate_keys --account specto -x <file>`), and never commit it or paste it anywhere public: whoever holds it can ship updates to every Specto install.

### Signing a release

After `swift build` has downloaded Sparkle's tools, sign the DMG with the key from the Keychain:

```bash
.build/artifacts/sparkle/Sparkle/bin/sign_update --account specto .build/release/Specto-1.0.0.dmg
```

(`Scripts/sign-update.sh` does the same with a key file or `SPARKLE_PRIVATE_KEY`, but looks for `sign_update` only in Xcode's DerivedData and on `PATH`.) Then add an `<item>` at the top of the channel in `appcast.xml` with:

- `sparkle:edSignature` and `length` as `sign_update` prints them
- `sparkle:version` set to the build number and `sparkle:shortVersionString` to the version
- the release asset's URL, `https://github.com/czubaker/Specto/releases/download/1.0.0/Specto-1.0.0.dmg`
- `<sparkle:minimumSystemVersion>15.4</sparkle:minimumSystemVersion>`
- `<sparkle:releaseNotesLink>` pointing at the GitHub release

Commit it to `main` after the release is published (the asset must exist first); Sparkle sees it within minutes.

## Homebrew

`brew install --cask czubaker/tap/specto` installs Specto from the tap [czubaker/homebrew-tap](https://github.com/czubaker/homebrew-tap), a repository holding only `Casks/specto.rb` (ADR-0061). The cask is marked `auto_updates`, so `brew upgrade` leaves Specto to Sparkle, and it clears the quarantine flag on the installed app, because Specto isn't notarized.

`Scripts/update-homebrew-cask.sh VERSION` sets the cask's version and SHA-256 to the release's DMG and pushes the change to the tap. Before it does, it downloads the DMG attached to the GitHub release and checks it against the signature in `appcast.xml` on `main`, which only Specto's private update key can make, so run it after the appcast is pushed. It also checks the DMG against `.build/release/Specto-VERSION.dmg` when that's still there. It needs `gh` signed in with push access to the tap, the update key in the Keychain, and Sparkle's `sign_update` from `swift build`. It leaves pre-releases out, and moves the cask to an older version only with `ALLOW_DOWNGRADE=1`. Homebrew users get the new version on their next `brew install` or `brew upgrade --greedy`; everyone else gets it from Sparkle as usual.

## CI

Pull requests get fast checks; `main` gets the full matrix (ADR-0065). Before a release, check
that `main`'s latest Test Suite and Dev Build runs passed: pull requests don't run the UI tests,
macOS 15 or the release build.

- `tests.yml` runs the pinned SwiftFormat and the unit tests on macOS 26 for pull requests. On `main`, and when run by hand
  (`gh workflow run tests.yml --ref <branch>`), it runs them on macOS 26 and 15, along with the UI
  tests against a packaged debug build.
- `lint.yml` runs SwiftLint on Linux.
- `dev-build.yml` packages a universal `0.0.0-dev.<sha>` build and keeps its DMG as a workflow
  artifact for 30 days. It runs on `main`, and on pull requests that change packaging.
- `api-explorer.yml` builds the API explorer and smoke-tests it against YouTube Music.

None of them need repository secrets. [`old-ci.md`](old-ci.md) describes the CI before ADR-0065,
which ran everything on every pull request.
