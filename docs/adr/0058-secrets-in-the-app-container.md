# ADR-0058: Secrets in the app container, not the Keychain

## Status

Accepted.

## Context

Specto's releases are ad-hoc signed: the project has no Apple Developer ID, so there is no Team ID
in the signature. Release builds kept two kinds of secrets as generic passwords in the login
Keychain:

- the sign-in backup: the archive of Google auth cookies (`com.czubaker.specto.auth-cookies`,
  account `youtube-music-cookies`) and its restore policy (account
  `youtube-music-cookies-restore-policy`), see [ADR-0041](0041-non-destructive-session-loss.md);
- the Last.fm session key and username (`com.czubaker.Specto`, accounts
  `com.czubaker.Specto.lastFMSessionKey` and `com.czubaker.Specto.lastFMUsername`).

The login Keychain ties each item to the app that wrote it. An app without a Team ID is known by
its code hash, which changes with every build. After every update, macOS therefore asked for the
user's login password before Specto could read each item, and a sandboxed ad-hoc build can also
hang inside `SecItemCopyMatching` (AGENTS.md). Debug builds avoided both by keeping the sign-in
backup in a file.

Other ways to keep the Keychain:

- **A stable self-signed certificate.** It has no Team ID either, so the Keychain would still see
  each build's code hash, and it adds a signing identity the maintainer has to keep and back up.
- **The data protection keychain.** It needs an application identifier from a provisioning
  profile, which needs the Apple Developer Program.
- **Developer ID signing.** This is the real fix, and it needs the Apple Developer Program too.

The Keychain protected little. Specto's WebKit data store (`WKWebsiteDataStore.default()`) keeps
the whole Google cookie jar, including every cookie in the backup, unencrypted in the app's
sandbox container. The backup was an encrypted copy of part of a file next to it. The container is
inside the user's home folder, where other accounts can't read it, and macOS asks the user before
another app reads an app's container.

## Decision

- **Every build keeps these secrets in its container**, in `Application Support/Specto/`, as files
  that only their owner can read (mode 0600): the cookie archive in `cookies.dat`, its restore
  policy in `cookies.dat.restore-policy`, and the Last.fm credentials in
  `scrobbling-credentials.json`. Debug builds already used the two cookie files.
- **The Keychain items move once.** The first release build with this change reads the restore
  policy, then the cookie archive, during the startup restore and before the policy decides
  anything. It writes each to its file, replacing any file already there (release builds never
  wrote these files before), then deletes the item. The Last.fm items move on a background thread
  right after launch, and a value already in the file wins. Debug builds copy the Last.fm items
  but leave them in the Keychain for the release build, which reads the same items, and leave the
  cookie items alone.
- **The move is never repeated.** A UserDefaults key records that it ran before the first read, so
  a prompt the user denies or quits doesn't come back at the next launch. An item that can't be read
  or stored stops the items after it, so a cookie archive never arrives without the restore policy
  that may deny it (an interrupted login leaves it denied). If the user signs out while a prompt
  waits, the cookie items read after it are deleted from the Keychain instead of written back.
- **Removed:**
  - the Keychain backend for the cookie backup;
  - `SPECTO_DEBUG_COOKIE_STORAGE=keychain`;
  - the debug export to `cookies.dat`, since the backup is that file now;
  - the file-to-Keychain migration inherited from early Kaset versions, which no Specto build
    needs.
- **Renamed:** `KeychainCookieStorage` to `AuthCookieStorage`, and `KeychainCredentialStore` to
  `ScrobblingCredentialStore`. The sign-out tombstone keys stay as shipped.

## Consequences

### Positive

- Updates no longer ask for the user's password, and Specto never waits on the Keychain at launch.
- Debug and release builds store the sign-in backup the same way, so the debug build tests the
  release path.
- `api-explorer` finds a release build's backup in its container, as it does for debug builds.

### Negative

- People who installed 1.0.0 or 1.0.1 see macOS ask one last time, for each item, when the first
  release with this change starts. If they deny it, they stay signed in through WebKit's own
  cookie store, a Last.fm connection has to be made again, and the old items stay in the Keychain
  until they delete them in Keychain Access. Signing out of Specto doesn't remove them: deleting an
  item an older build wrote can ask for the password too, and the sign-out cleanup runs again at
  every launch while the backup may not be restored.
- The Last.fm session key, which can scrobble to the user's account, is now unencrypted in the
  container, like the Google cookies already were. It can be revoked on Last.fm.
- Like the rest of the container, the files are in the user's Time Machine backups.
- If Specto is signed with a Developer ID one day, moving the secrets back to the Keychain is a new
  decision.
