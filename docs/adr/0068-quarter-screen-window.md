# ADR-0068: The main window fits a quarter of a MacBook screen

## Status

Accepted

## Context

The main window couldn't get smaller than 980 × 600 points of content, more
than half the width of every MacBook screen. People who tile windows, with
macOS tiling or a tiling manager, couldn't put Specto in half of the screen
beside another app, or in a quarter beside three others.

The smallest MacBook screen is 1440 × 900 points. Less the menu bar (24) and a
Dock at the bottom (about 64), a quarter is about 720 × 405, and tiling
managers leave gaps between the windows. The window's toolbar adds 52 points
above the content.

The 980-point floor came from the sidebar Specto had before its tabs
(ADR-0052): the player bar's compact breakpoint was derived from it.

## Decision

- **The content's minimum is 640 × 340 points** (`MainWindowLayout`), so the
  whole window can get as small as 640 × 392.
- **The player bars keep their compact breakpoint at 736 points**, the value
  the old floor gave it, so a window at its old sizes looks as it did. Below
  it the bars were already built to fit narrower: the music bar shows the
  artwork without the title, and the YouTube bar drops its details first.
- **The tab bar needs nothing new.** Tabs that don't fit already go into
  More (ADR-0052); at 640 points at least the first tab shows beside More.
- **The YouTube watch page becomes one column** when it's narrower than the
  360-point rail beside a 400-point column: the rail goes below the title and
  description and above the comments, as on YouTube's own narrow page, so
  the comments' endless pages can't push it out of reach.
- **The full screen player lets artwork shrink to 120 points** (a 16:9 video
  to as tall), so in a small window it no longer reaches up under the top
  capsules.

## Consequences

- Specto tiles 2 × 2 with three other apps on every MacBook, and in half of
  any Mac screen.
- Overlays keep their widths (the queue panel's 400 points, lyrics' 280); at
  640 points they cover most of the page while open, which is what opening
  them asks for.
- Views added later have to work at 640 × 340. The layout tests check the
  window still fits a quarter of a 1440 × 900 screen.
