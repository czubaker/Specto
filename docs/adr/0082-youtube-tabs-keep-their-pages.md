# ADR-0082: YouTube's tabs keep their pages, and Last Used opens the tab last on screen

## Status

Accepted on 2026-12-15, at the user's word ("Да, помнить"; "Починить, и для YouTube"). Built
and unit-tested on macOS 26, and built for iPhone and iPad. The pull request (#80) says what was
seen on screen before it merged.

## Context

- **Tabs.** On the Mac, YouTube's tabs share one navigation path
  (`YouTubeViewModelStore.navigationPath`), and picking another tab emptied it. A channel opened
  on Subscriptions was gone after a look at Home. YouTube Music's tabs each have a stack of
  their own, which starts empty too; this decision is about YouTube.
- **Last Used.** Settings › General › Default Page on Launch offers Last Used, and it never
  worked: `SettingsManager.lastUsedPage` was read and never written or saved. The setting also
  covered YouTube Music alone; YouTube always opened on Home.

## Decision

### A tab comes back with the pages it was left on

- `YouTubeTabPages` keeps the path of each tab that isn't on screen. `YouTubeViewModelStore.changeTab`
  keeps the path of the tab left and shows the one kept for the tab picked;
  `YouTubeContentView` calls it when the selection changes.
- **The stack of the tab picked sees none of the old tab's pages.** SwiftUI builds it a moment
  before the selection's change handler runs, with the path as it stands; a video page built
  there took the playing video and gave it up again as the path moved on, so a video in the
  pop-out window popped out a second time, and a live stream whose page was covered stopped.
  The store keeps the tab its path belongs to (`pathTab`) and gives a stack its pages only when
  they are that tab's (`path(for:)`).
- **A click on the tab already open goes to its first page**, as before.
- **Search keeps nothing.** It is not a tab: it opens on its field, and puts back the page it
  covered when it closes (`NavigationHistory`'s pending path, which wins over the kept pages).
- **Kept for the session, per account.** Nothing is saved to disk; another account, or another
  profile, starts every tab on its first page (`resetForAccountChange`).
- **The tour's step for the tabs says so** (revision 1.10.0), with how to get a tab's first page.

### The video's page, the player bar's video, the pop-out window and full view

A video's page takes the player when it comes up: it starts its video, or pulls the one playing
out of the player bar into itself. A stack rebuilt with its path brings its covered pages up
too. Keeping video pages blindly would start a video on a click on a tab, or take the playing
one into a page that is out of sight.

- **Leaving a tab is leaving the video's page, as it always was.** A playing video does what
  Settings › YouTube says for leaving: it shrinks into the player bar, pops out to its window,
  or stops. A paused one stops. Nothing here changes that.
- **One video page can come back: the page on top, while its video is still the one playing.**
  Coming back to the tab then shows the page and the video goes back into it, from the bar or
  from the pop-out window, as going back to a covered video page already does.
- **Otherwise the tab comes back on the page under the video's**: when the video was stopped,
  or another one has been started since.
- **A video page under another page is left out of what comes back**, whatever plays. Back from
  a channel opened from a video then goes to the page before the video; the video itself is in
  the player bar or its window, one click from its page.
- **Full view** is a video's page filling the window. A tab picked while in it (by the View menu
  or its shortcuts; the toolbar is hidden) leaves that page like any other.

### Back and Forward

- **Back goes back within the tab on screen** and never changes the tab. On a tab that came back
  with its pages, Back goes to the page under the one on top.
- **Forward is forgotten when the tab changes**, as before (`NavigationHistory.clearForward`).

### Last Used

- The main window writes the tab on screen as it changes: `settings.lastUsedMusicTab` and
  `settings.lastUsedYouTubeTab`, each tab's own identifier. Search is not kept.
- With Last Used, each source opens on its tab last on screen (`launchNavigationItem`,
  `launchYouTubeNavigationItem`). With any other choice YouTube Music opens on that page and
  YouTube on Home, as before. The source itself was already kept (`settings.appSource`).
- Only the tab is kept across launches, not the pages open on it.
- With YouTube alone (Show: YouTube), the setting used to be hidden. It is shown with two
  choices, Home and Last Used; a YouTube Music page picked earlier reads as Home there and stays
  picked for when YouTube Music is shown again.

## Consequences

- A tab can come back on a page whose data is stale; the page's own loading and Refresh apply.
- A tab left on a paused video comes back without the video's page. Keeping it would need a
  video page that can appear without starting its video; that is a change to the player's
  hand-off, left for when it is asked for.
- The pages Search puts back are not filtered the same way: a covered video page still comes
  back when Search closes, as it did.
- The iPhone and iPad app has its own navigation and is not changed.
