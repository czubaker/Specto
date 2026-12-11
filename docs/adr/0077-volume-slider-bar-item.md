# ADR-0077: A Volume Slider item for the player bars, and a restyled volume popover

## Status

Accepted.

## Context

Both player bars (YouTube Music's `PlayerBar` and YouTube's `YouTubePlayerBar`) have a **Volume**
button. It opens a small popover, a borderless child panel (`PlayerBarVolumeOverlayHost`), with a
vertical slider. Changing the volume always takes two steps: open the popover, then drag. Bars in
other players often show the slider itself. The popover was a hand-drawn rounded rectangle with a
thin track and a tinted fill, and didn't look like the Liquid Glass of the rest of the bar.

The maintainer asked for:

- a horizontal volume slider as an item of its own that can be put on the bar, next to the Volume
  button, not in its place;
- that it look at home in the bar, with the brand accent;
- a nicer popover in the app's Liquid Glass style, keeping drag, scroll, the keyboard, VoiceOver
  and the boundary haptic.

## Decision

- **A new item, `volumeSlider`, in both bars.** `MusicPlayerBarItem.volumeSlider` and
  `YouTubePlayerBarItem.volumeSlider` ("Volume Slider", `speaker.wave.2`, in the Playback group of
  the customization sheet). It may sit in the leading, center or trailing area, not in the
  settings menu: a menu has no room for a slider. Neither standard layout has it, so nothing
  changes for anyone until they add it in the customization sheet (right-click the bar, then
  **Customize Player Bar…**).
  Saved layouts that name it in the settings menu drop it, as for any item in an area it can't
  sit in.
- **`isSlider` on `PlayerBarItemKind`.** The customization sheet draws a slider's chip wider, with
  a short track after the symbol, so the sheet shows what will appear on the bar.
  `YouTubePlayerBarMetrics.width(of:)` reserves its 104 pt, so the YouTube bar's breakpoints
  account for it.
- **One slider view, two shapes.** `PlayerBarVolumeSlider` replaces `PlayerBarVerticalSlider` and
  has an `axis`:
  - **`.horizontal`, on the bar:** a speaker that shows the level (`speaker.slash.fill`,
    `speaker.wave.1.fill`, `speaker.wave.2.fill`), then the timeline's own track and thumb
    (`PlayerBarSliderVisuals`), filled with the brand accent. It has **no glass of its own**: the
    bar is already a glass surface in a `CompatGlassContainer`, and glass placed inside it would
    merge into the bar's glass or stack glass on glass. Because it draws no material, it looks the
    same on macOS 15.
  - **`.vertical`, in the popover:** a capsule 30 × 128 pt that fills with the brand accent from
    the bottom. The speaker sits at its foot and turns white where the fill covers it. The capsule
    sits in a glass capsule (`compatGlass(in: .capsule)`, concentric, 5 pt around it) in its own
    panel, so it is glass on the desktop, not on the bar. On macOS 15, `compatGlass` falls back to
    a material with a soft shadow (`compatGlassFallbackShadow`). The panel is sized from the same
    metrics (`PlayerBarVolumeSliderMetrics.popoverSize`).
- **The same behaviour in both shapes.**
  - Drag from where you press. The horizontal slider fills from the leading edge, so it runs
    right to left in right-to-left languages.
  - Scrolling over it: a wheel notch is 5 %, and trackpad scrolling is proportional (200 pt for
    the whole range). Fingers up is louder, whichever way the content scrolls. The monitor acts
    only over the slider in a visible window and consumes those events, so the page under it
    doesn't scroll too. A trackpad gesture is the slider's only if it began over it, so a page
    scroll that drifts onto the bar stays the page's. The momentum after a flick is swallowed
    but never changes the volume, since no finger is on the trackpad then
    (`PlayerBarVolumeScrollLatch`).
  - The arrow keys with keyboard navigation on (5 %). Left and right work only on the horizontal
    slider.
  - VoiceOver: an adjustable element named "Volume" with the value as a percentage.
  - The trackpad taps once on reaching 0 % or 100 % while dragging or scrolling, never on a click
    (ADR-0076).
- **Volume writes as before.** YouTube Music commits through `PlayerService.setVolumeImmediately`
  while an edit is in progress and once more when it ends. YouTube sets
  `YouTubePlayerService.volume`. The popover and the bar item share the same state, so they never
  disagree.
- **The tour shows it.** The player bar step's text mentions the slider, with revision `1.8.0`
  (ADR-0067).

## Consequences

- One drag changes the volume when the item is on the bar. The Volume button stays for anyone who
  wants the bar compact.
- The slider takes 104 pt, so on a narrow window the YouTube bar hides its details sooner when it
  is placed. That is the same trade-off as any other item.
- `PlayerBarVerticalSlider` is gone. Code that wants a volume slider uses `PlayerBarVolumeSlider`.
