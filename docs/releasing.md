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

   It builds a universal (`arm64` and `x86_64`), ad-hoc signed release app, checks it with `Scripts/verify-release-app.sh`, writes `.build/release/Specto-1.0.0.dmg`, and prints its SHA-256 and the `gh release create` command for it.
3. Push the commit the DMG was built from, write the release notes, and run the printed command, for example:

   ```bash
   gh release create 1.0.0 .build/release/Specto-1.0.0.dmg --repo czubaker/Specto \
     --target <commit> --title "Specto 1.0.0" --notes-file notes.md
   ```

4. Once Specto has its own update key (below), sign the DMG and add it to `appcast.xml`.

## Updates (Sparkle)

The app reads its update feed from `appcast.xml` on `main`:

```
https://raw.githubusercontent.com/czubaker/Specto/main/appcast.xml
```

`Scripts/build-app.sh` writes that URL into `SUFeedURL` (override with `SPECTO_SPARKLE_FEED_URL`). Automatic checks and automatic installs are off (`SUEnableAutomaticChecks` and `SUAllowsAutomaticUpdates` are false; `SPECTO_SPARKLE_AUTOMATIC_UPDATES=true` turns both on for a build). People can still check by hand in Settings → General → Updates.

The feed is empty for now. Sparkle needs an EdDSA key to accept an ad-hoc signed update: without one it falls back to Apple code signing, which no two ad-hoc builds satisfy. Kaset's public key was removed in the rename because only Kaset's maintainer holds its private key.

### TODO: give Specto its own EdDSA key

Do this before publishing 1.0.0 if possible: a build that ships without the public key can't take any Sparkle update, so its users would have to download the next version by hand.

1. Build once (`swift build`) so SwiftPM downloads Sparkle's tools, then generate the key pair:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys
   ```

   The private key goes into your login Keychain and the public key is printed. Back up the private key (`generate_keys -x <file>`) somewhere safe outside the repository. Never commit it or paste it anywhere public: whoever holds it can ship updates to every Specto install.
2. Make the public key the default of `SPECTO_SPARKLE_PUBLIC_ED_KEY` in `Scripts/build-app.sh`. The public key isn't a secret. Once a build ships with it, the key can't change without breaking updates for that build.
3. For each release, sign the DMG with the key from the Keychain:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/sign_update .build/release/Specto-1.0.0.dmg
   ```

   (`Scripts/sign-update.sh` does the same with a key file or `SPARKLE_PRIVATE_KEY`, but looks for `sign_update` only in Xcode's DerivedData and on `PATH`.) Then add an `<item>` to `appcast.xml` with the printed `sparkle:edSignature` and `length`, `sparkle:version` set to the build number, `sparkle:shortVersionString` set to the version, the release asset's URL (`https://github.com/czubaker/Specto/releases/download/1.0.0/Specto-1.0.0.dmg`), and `<sparkle:minimumSystemVersion>15.4</sparkle:minimumSystemVersion>`. Commit it to `main`; Sparkle sees it within minutes.

## CI

- `tests.yml` runs the unit tests on macOS 26 and 15, and the UI tests against a packaged debug build.
- `lint.yml` runs SwiftLint and the pinned SwiftFormat.
- `dev-build.yml` packages a universal `0.0.0-dev.<sha>` build and keeps its DMG as a workflow artifact for 30 days.
- `api-explorer.yml` builds the API explorer and smoke-tests it against YouTube Music.

None of them need repository secrets.
