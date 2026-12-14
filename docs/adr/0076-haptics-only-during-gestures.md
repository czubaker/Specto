# ADR-0076: Haptics only during gestures, never on clicks

## Status

Accepted.

## Context

`HapticService` taps Force Touch trackpads through `NSHapticFeedbackManager`. Over time it gained
calls on clicks all over the app: like and dislike, the player bar's buttons (the Volume button
among them), the source switch and tabs, pressed cards and rows (`InteractiveCardStyle`),
context-menu actions, and the results of actions such as "added to library" or a failure. There
were 86 of these.

The maintainer noticed that clicking the Volume button ticks the trackpad twice, while the gear
button ticks once. A trace in a debug build (a local monitor for mouse-down and mouse-up, and a
log of every pattern the default haptic performer was asked to play; 2026-12-11) showed why:

- Each real click on the Volume button played exactly one app pattern, `.alignment` from
  `HapticService.toggle()` in `PlayerBar.toggleVolumePopover`, 18–82 ms after mouse-up.
- AppKit played nothing else, and no second handler ran.
- The gear is a SwiftUI `Menu`, which calls no haptic.

So the "double" tick was the trackpad's own click followed by the app's tick. A Force Touch
trackpad already clicks, at the system level, on every click, so an app tick on a click repeats
feedback the user already felt, a fraction of a second late. The maintainer asked why the app
taps the trackpad on clicks at all.

## Decision

- **No haptic on any click.** Every haptic that a button, menu item, card, tab, like or completion
  played is gone, and `InteractiveCardStyle`, `InteractiveRowStyle` and `PressableButtonStyle` no
  longer take a `hapticFeedback` option.
- **Haptics only during gestures with no click of their own.** `HapticService.FeedbackType` has
  two cases:

  | Case | Pattern | When |
  |------|---------|------|
  | `.sliderBoundary` | `.levelChange` | A slider being dragged or scrolled reaches 0% or 100% |
  | `.swipeThreshold` | `.alignment` | A two-finger swipe back goes far enough to navigate |

  Arrow keys and VoiceOver adjustments don't tap the trackpad either: the user's hands aren't on
  it.
- **The setting stays.** Settings → General → Haptic Feedback still turns these off, and Reduce
  Motion still silences them. Its help text now says when the app taps and that clicks get no
  extra tap.
- **A rule for new code.** AGENTS.md says not to call `HapticService` from a click, a menu or a
  completion.

## Consequences

- One click is one tick, from the trackpad itself, everywhere in the app.
- The haptic that is left marks something the user can't otherwise feel: the end of a drag that
  has no detent, or the point where a swipe commits.
- Feedback that a click worked now comes only from what's on screen (the filled heart, the toast,
  the popover), as in other Mac apps.

## On iPhone and iPad (2026-12-14)

The rule holds there too, by the maintainer's word ("Убрать"): no haptic on a plain button tap.
A phone has no click of its own, so this is not the trackpad's double tick; the reason is one
rule on every platform, and taps that ticked only on some buttons (play/pause and Copy Link did,
most menu items did not).

- **Gone:** the tick on play/pause (the player's controls, the mini player, Now Playing, a double
  tap in the middle of the video), Like, repeat, Shuffle, the source switch and the switch between
  a song's two pages, Copy Link, a category or a channel's bell option picked, Reply, a lyrics
  line tapped and the lyrics' timing buttons, Undo, and the tick after subscribing to an artist or
  adding a podcast.
- **Stays:** the tick when holding the video starts double speed. It is a gesture with nothing
  else to feel, and the controls are hidden while it lasts.
- A slider's end and the swipe back have no haptic of the app's on iOS; the system gives its own.
- AGENTS.md's rule ("`HapticService` on a click, menu item or completion") now reads for the
  mobile apps as it does for the Mac.
