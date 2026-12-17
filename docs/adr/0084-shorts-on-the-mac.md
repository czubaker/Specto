# ADR-0084: Shorts on the Mac

## Status

Accepted on 2026-12-16, at the user's word ("Да, после SponsorBlock"). The pull request says what was seen on screen. The signed-in path below is built from the iPhone's measured one; signed in seen in 1.13.0, 2026-12-17, in the user's app (watch history not checked).

## Context

- The Mac's Shorts tab was a bare vertical pager: one short to a page, snap paging, and the first short started as soon as the tab showed, also on a launch on Shorts and through Last Used. No like, comments, share, channel, pause by click, keys or end.
- A short that ended went on to a related video (Autoplay), as any video does.
- On the iPhone a signed-in viewer's short is answered with `303 → /shorts/<id>` by YouTube and plays without the account (ADR-0080); the Mac's navigation rules refused that redirect with no fallback, so a signed-in viewer's shorts most likely stood still.

## Decision

- **A page per short, with its furniture beside it.** The short, 9:16, and to its right the channel (a click opens its page in the Shorts tab), the title, the views, Like and Dislike (the player's own rating of the video playing), Comments, Share and More (Open Video Page). Its context menu is every video's. Comments open in a panel beside the short (over it, in a window too narrow for both): the watch page's comments, now a view of their own (`YouTubeCommentsSection`). Past the last short, an end page pauses the short and offers a new feed.
- **No short starts by itself.** A short starts only after a hand asked for one: picking the Shorts tab on its first page (`YouTubeViewModelStore.takeShortsArrivalByHand`), a scroll, ↑ ↓ Page Up Page Down, Space, or a click on a short. A launch on Shorts, Last Used, coming back from YouTube Music, another account, or Back to a Shorts tab that kept a page show the short still, under a Play mark.
- **Moving.** A scroll moves one short however hard (`.viewAligned(limitBehavior: .alwaysByOne)`); ↑ ↓ and Page Up/Down go one short, Space pauses and plays. The pager reads to VoiceOver as "Short 3 of 20".
- **One feed logic for Mac and iPhone.** `ShortsFeedPlayback` (a short that ends plays again; Next is the feed's next short; the feed follows the player) and `ShortsPageRedirect` move from the iPhone app to `Services/API` (not on the Watch). On the Mac the web view answers `takesOverAfterFinish` and `takesOverSkipForward` with them.
- **Signed in, as on the iPhone.** The redirect to a short's Shorts page is recognised on the Mac too, in the account's own store: refused, and the short plays again in the store that keeps no cookies; the feed's later shorts start there at once until the account changes. `SignedOutWatchReporter` moves to shared code and tells YouTube what such a short played (ADR-0080's two `s.youtube.com` calls), so it reaches the account's watch history; on the Mac it watches the web player's cookie-free store with an account signed in. This is the behaviour the user approved for the iPhone's shorts on 2026-12-12, now on the Mac too.
- **Without cookies the Mac's rules stay.** YouTube sends a short's watch page to its Shorts page in the store without cookies too, once a short has played there (seen as the Guest on 2026-12-17). There the Mac's older navigation rules already carry the load on, and the short plays; the refusal above would leave it blank, so it applies only to the account's store.
- **Watch history.** The Guest's shorts are recorded like any video once they really play (`GuestWatchRecorder`). Signed in with cookies, YouTube's page counts them. Signed in through the redirect, the reporter does, after a second of playing.
- **SponsorBlock** applies to shorts like any video; shorts are almost never marked.
- **The tour** has a step for the Shorts page at 1.13.0, on the buttons beside the short.

## Consequences

- The first signed-in short of a launch is loaded twice on the Mac too (once to meet the redirect).
- Leaving the Shorts tab stops the short, as before: it doesn't move to the player bar, and the bar shows a short only while its page is on screen. A page opened over the pager (the channel, the video's page) pauses the short; Back finds it paused. A short opened on its own page is a video like any other.
- The Mac's signed-in path stays unverified until a signed-in short is played with the user's OK.
