# ADR-0070: Several Google accounts on one Mac

## Status

Accepted.

## Context

Specto signed in to one Google account at a time. Using another meant
signing out, which deletes the session, and signing in again. The plan for
profiles settled on up to five Google accounts next to the Guest
(ADR-0069), switched from the account menu.

Everything that keeps a session safe is built around a single session: one
`WebKitManager` on the default data store, one backup file (`cookies.dat`,
ADR-0037, ADR-0058), one restore policy, the sign-out tombstone, and the
generation counters that keep a late save from bringing a signed-out session
back. All of it is process-wide state.

Two alternatives were rejected:

- **A data store per account.** It isolates everything, but every piece of
  that state would have to be keyed by account, web views rebuilt on each
  switch, and the shared extension controller checked against several data
  stores.
- **Google's multi-login in one cookie jar** (`authuser=N`). Signing out
  signs out of every account at once, the indexes shift when one goes, and
  every request would need the index.

## Decision

- **One account is signed in at a time**, where a session always was: the
  default data store's cookie jar and `cookies.dat`. The other accounts'
  sessions are archives in the same format, one per account, at
  `Application Support/Specto/Profiles/<id>/cookies.dat`, next to the Guest's
  `Profiles/guest/Library`.
- **`Profiles/profiles.json`** (`GoogleProfilesSnapshot`) lists the accounts:
  an ID, the name, a masked email ("j•••@gmail.com"), a hash of the email to
  recognize an account signed in again, the avatar URL, the channel it last
  used, and when it was added and last used. The hash is SHA-256 of the email
  behind a fixed prefix, cut to 128 bits. It isn't salted: someone who reads
  the file can check an address they already know against it. It never holds a full
  email address, a cookie, or a SAPISID. It and the archives are owner-only
  files (`OwnerOnlyFile`, mode 0600). Profile IDs are lowercase UUIDs, the
  only names accepted for folders.
- **Switching** (`GoogleProfileManager.switchToProfile`):
  1. `AuthService.switchGoogleSession` fences account work as a sign-out
     does: the identity generation advances, library mutations drain, and
     cached responses are dropped. Login-status checks are ignored until the
     switch ends, since the jar holds neither session for a moment. A
     sign-out that begins meanwhile wins: once it has begun the switch
     replaces nothing, and it waits for the switch to end before it clears
     the cookies, so no session is left behind. The account signed in when
     the switch ends is removed, as after any sign-out.
  2. `WebKitManager.switchAuthSession` stops backups
     (`isSwitchingAuthSessions`) and waits for a backup that already read the
     outgoing cookies. It then hands the outgoing session's archive, from the
     live jar or else the backup file, to the manager, which saves it in the
     outgoing account's folder. If that save fails, or the signed-in
     session can't be archived, nothing changes.
  3. The backup file gets the incoming archive. The write queue reserves a
     generation, so a save that started earlier can't overwrite it, and the
     restore policy is allowed again. Both happen under the lock a sign-out
     invalidates under, so a sign-out that began during the switch leaves
     no session file behind. The live jar's login cookies are
     cleared, including Google's own (`LSID`, `ACCOUNT_CHOOSER` and the
     rest), and the incoming ones are set and read back, as the launch
     restore does.
  4. An incoming session refused before anything was written changes
     nothing. One that can't be signed in with, because its saved copy
     can't be read or its sign-in cookies have expired, is checked before
     anything is parked; its account is removed, since switching to it
     would fail the same way every time, and can be added again. If it
     fails after that, the outgoing one is put back. If
     neither can be, the outgoing session stays saved in its folder, so it
     can be switched to again, and no account is active: the jar may hold
     either session, so the next switch can't park it over a saved one.
     The state names whichever session the jar holds, and when its
     accounts load, the account they belong to becomes the active one. It
     keeps its saved copy, since the backup file may not hold that session
     yet; an active account with a saved copy stays listed if a later
     launch restores another one.
  5. `AuthService` reads the session again and its state names whoever is
     signed in. The window reloads its pages as after a sign-in, and the
     accounts load again. An incoming session with the same SAPISID leaves
     the state as it was, so the switch loads them itself.
- **A switch survives a crash.** It copies before it deletes, and
  `profiles.json` records the switch (`pendingSwitch`) before anything else
  changes. At launch, before anything reads the backup file,
  `GoogleProfileStore.recoveredAtLaunch()` compares the backup file with the
  incoming account's folder and the outgoing one's parked copy: the incoming
  session finishes the switch, the outgoing one undoes it, no backup means
  nobody is signed in, and a file that can't be read leaves it for the next
  launch. Recovery saves the registry before it deletes the redundant
  copy. Backups made since the switch refresh the session's cookies, so
  when the bytes match neither copy, the primary sign-in cookie decides; if
  it can't, both copies stay and no account is active until the session's
  accounts load. The saved copy a switch leaves
  redundant is deleted only once `profiles.json` no longer records the
  switch. If that save fails, every copy stays and the file keeps the
  record for the next launch, while the running app follows who is signed
  in, so a later switch parks each session under its own account. A record
  that launch recovery couldn't settle makes the list read-only until a
  launch does.
- **Adding an account.** "Add Google Account…" opens Google's sign-in in a
  sheet with its own in-memory data store, without extensions and with
  passkeys hidden as in the sign-in sheet (ADR-0033). The signed-in account
  isn't touched until the new account has a session that reads the same
  twice in a row. Its auth cookies then become an archive, and the manager
  switches to it as to a saved account. If the new session doesn't take, it
  is forgotten.
- **Following the session.** When the signed-in session's accounts load, the
  active account takes its name, masked email, and avatar. A session from
  before this change becomes the first saved account. When the same Google
  account signs in again, the fresh session wins and its older saved copy is
  deleted. When another saved account signs in through the sign-in sheet, it
  becomes the active one.
- **Each account keeps its own channel** (brand account, ADR-0023):
  `selectedBrandId` is saved with the outgoing account and restored with the
  incoming one.
- **Signing out** signs the active account out of this Mac as before,
  sign-out tombstone included, removes it from the list, then switches to the
  account used most recently, if there is one. Signed out, the menu still
  lists the saved accounts. Removing a saved account is switching to it and
  signing out. A sign-out that starts elsewhere, such as the sign-in sheet's
  recovery, or a session that is gone at launch removes the active account
  too. An expired session that asks to sign in again keeps it.
- **Up to five accounts.** A `profiles.json` that can't be read, or that a
  newer Specto wrote, makes the list read-only: no switching, no adding, and
  the file is never replaced.
- Unit tests and UI-test mode keep the list and archives in memory.

## Consequences

- Switching accounts takes a moment and reloads the pages, like signing in.
  Before, it meant signing out and typing a password again.
- The login cookies on youtube.com and google.com are separate between
  Google accounts. The rest of the shared data store isn't: preference
  cookies such as `PREF`, YouTube's local storage, and the HTTP cache carry
  over, and so do the sign-in cookies Google sets on its country domains
  (google.cz and the like), which sign-out doesn't clear either. None of
  them is the session YouTube and the API clients use.
- Saved sessions sit on disk with the same protection as the backup file:
  owner-only, inside the app's container (ADR-0058). Google can still expire
  them. A saved session Google expired switches in and then asks to sign in
  again, as an expired session does at launch. One whose sign-in cookies
  are past their dates is removed when it's chosen.
- The sign-in, sign-out, and restore code paths keep their single-session
  shape. A new piece of process-wide session state has to be checked against
  switching, as `isSwitchingAuthSessions` is for backups.
- The Guest is unchanged and stays one click away in the same menu.
