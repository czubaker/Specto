# ADR-0037: Deferred cookie restoration

## Status

Accepted

## Context

WebKit can retain a valid Google session when the native cookie archive is
missing. Archive storage or its restore policy can also be temporarily
unreadable. Treating these states as failed cleanup makes a storage retry erase
the session. Allowing backups during that delay can overwrite the retained
archive with an older live cookie jar.

## Decision

Startup restoration returns `ready`, `unavailable`, or `failed`.
`unavailable` preserves both stores and blocks authentication, login WebView
creation, and cookie backups. Retry joins one restoration task and reads the
policy and archive again. Only `failed` requires the existing cleanup flow.
Explicit sign-out still fences pending restoration and invalidates both stores.

An allowed policy with no archive preserves the live WebKit session. A denied
policy clears it. A readable archive remains authoritative, and invalid archive
contents retain the existing quarantine behavior.

A partial Google session without a primary YouTube authentication cookie can
start login. Its native archive baseline is empty, while rollback retains the
complete live Google and YouTube cookie jar captured before login.

The root task follows startup readiness and authentication state and owns account
loading for startup, sign-in, and recovery. Unavailable storage and pending
authentication checks defer playback cleanup, preserving the saved queue and
current track throughout recovery. Resolving storage restarts startup even when
authentication remains logged out. Saves and data-store reloads preserve the
restored queue's guest or personal ownership until startup cleanup decides which
session to retain. Legacy sessions without an ownership marker remain private.
Explicit sign-out clears either kind of queue.

Recovery status and authentication publish together. The window keeps playback
hidden and offers a recovery entry point while restoration is unresolved. The
recovery sheet offers Retry and an explicit Sign Out to discard the saved session.
Sign Out cancels the pending authentication check synchronously when clicked,
before scheduling asynchronous sign-out. Cancelled status callers cannot start
another recovery check. A failed sign-out write leaves recovery and the failure
alert available for another attempt.

Initializing or active-login tasks cannot continue into playback cleanup.
Cancelling an early sign-in resumes the status check; its resolved state starts
the task that performs cleanup and account loading. A newly presented cleanup
sheet captures the last login attempt's identity so Retry retains ownership
after cancellation releases the active attempt.

## Consequences

Temporary storage failures keep a recoverable session intact across repeated
sign-in attempts. Authentication stays unavailable until a storage read succeeds
or the user explicitly signs out. Observer and forced backups share the same
restoration gate so neither can replace an archive before that decision.

## Addendum (2026-12-17): a live jar of the archive's own session wins

The archive is written five seconds after WebKit's cookies change. Google rotates the session's
`__Secure-1PSIDTS` and `__Secure-3PSIDTS` while YouTube is open, and refuses the cookies it has
replaced. An app quit, suspended or ended in those seconds (iOS ends suspended apps, and an
install or a debugger relaunch ends them too) kept an archive older than its jar. The next launch
put the archive back over the jar, YouTube answered with no accounts, and the user was signed out.
This happened on an iPhone on 2026-12-17.

- At launch, with a readable archive and an allowed policy, `StartupCookieChoice` compares the
  archive with the live jar in memory. When the jar holds the archive's own session (the same
  `SID` and `SAPISID` cookies, by place and value), every sign-in cookie the archive has, and
  both rotating cookies, none of them expiring earlier than the archive's, the jar is kept and
  the archive is rewritten from it. Every other case restores the archive as before: another
  account, no live session, part of one, a sign-in cookie the jar lost, or rotating cookies
  missing or older than the archive's. A denied policy, a missing
  archive and an unreadable one are unchanged.
- A kept jar keeps its other Google login cookies (`LSID` and the like); they belong to the same
  session. A restored archive still clears them.
- The log says only "Startup cookies: live jar kept" or "archive restored", and whether it was
  the same session: never a cookie's name, value or length.
- A backup still waiting out its debounce is written at once when the iPhone and iPad app goes to
  the background, inside a background task, and when the Mac app quits (`applicationShouldTerminate`,
  which Sparkle's install-and-relaunch and the Extensions restart also go through), for at most
  five and two seconds. Leaving and quitting never wait longer.
