# ADR-0053: One Corner Radius Scale, and Top-Aligned Cards

## Status

Accepted

## Context

- Rounded rectangles used whatever radius their view picked: 4, 5, 6, 8, 10, 12, 15 and 20 pt across some 65 sites, most with circular corners. A thumbnail inside a card, a badge inside a thumbnail, or a hover highlight around a row rarely matched the shape around it.
- In a YouTube grid, a video whose title fits on one line sat half a line lower than its two-line neighbour: `LazyVGrid` centres each cell in its row. Shelves (`CarouselShelfSection`) centred their cards too, and a lazy shelf sizes its height from the cards it has built, so later cards were squeezed: titles cut to one line, rail thumbnails shrunk.
- The first fix reserved both title lines in every card (`lineLimit(2, reservesSpace: true)`). Cards then shared one height, but a one-line title was followed by an empty line before the channel name, which read as a gap rather than alignment.

## Decision

- **`CornerRadius` is the scale** (`Sources/Kaset/Utilities/CornerRadius.swift`), drawn with continuous corners through `.rounded(_:)`:

  | Step | Radius | Used for |
  |------|--------|----------|
  | `badge` | 4 | The explicit badge, skeleton text lines |
  | `small` | 6 | Artwork up to about 56 pt: song, queue, search and notification thumbnails |
  | `medium` | 12 | Video thumbnails, card artwork up to about 200 pt, song row highlights, menu-like dropdowns, wells inside a panel |
  | `large` | 16 | Cards with an inset (chapters), in-page panels (watch page description, summary, live chat, lyrics), video row highlights, the watch page video, artwork of 200 pt or more |
  | `panel` | 20 | Floating glass panels and toasts |

- **Nested shapes are concentric**: inner radius = outer radius − inset (`CornerRadius.concentric`). Thumbnail badges sit 6 pt inside a `medium` thumbnail (6 pt); chapter thumbnails 8 pt inside a `large` card (8 pt); a video row's hover highlight reaches 4 pt past the row so it is `large` around the `medium` thumbnail. The radii are computed instead of using `ConcentricRectangle`, which needs macOS 26, so macOS 15 draws the same shapes.
- **Hover and click shapes follow the shape they sit on**: row highlights, card hover lifts and chapter cards pass their radius explicitly.
- Circles and capsules stay. The Spotlight-style prompt panels (command bar, Ask) keep 26 pt around a 20 pt field (ADR-0051). The player bars, mini player and What's New sheet keep their own radii.
- **Cards are top-aligned; the lines under a title follow it directly.** YouTube grids (`YouTubeGridZoom.columns`, `shortsColumns`), the Library and discography grids, and shelves place cards at the top of their row, so a row's thumbnails and first title lines share one top edge. A title takes up to two lines and the channel or metadata line comes right after it; cards in a grid row may end at different heights.
- **Shelf cards keep one height below their last line.** A card in a lazy shelf (YouTube Home rails, artist, Favorites, Podcasts, Moods shelves) wraps its text in `shelfCardHeight(spacing:lines:alignment:)` (`CarouselShelf.swift`): a hidden stand-in with every line filled (two title lines plus the lines under them) sets the card's height, while the visible text stays packed at the top. Every card in a shelf is as tall as its tallest possible neighbour, so the shelf never squeezes a later card, and the spare line sits at the card's bottom edge, not between title and channel. `VideoCard` does this only with `isInShelf`; in grids it sizes to its content.
- **Thumbnails crop to their frame**: the image fills a fixed-ratio frame from an overlay, so an image of another shape no longer resizes or spills out of its card.

## Consequences

- New views pick a step from `CornerRadius` instead of a number, and compute nested radii with `concentric`.
- In a grid, a row whose titles all fit on one line is shorter than one with a two-line title; the next row starts lower or higher accordingly.
- A new shelf card wraps its text in `shelfCardHeight` with lines matching its fonts and spacing; a grid card needs nothing beyond the grid's top alignment.
- The watch page's chapter cards still reserve both title lines (`lineLimit(2, reservesSpace: true)`); they predate this decision, and that shelf is outside it.
- `InteractiveRowStyle`, `ThumbnailHoverLift` and `cardArtworkHoverLift()` still default to 8 pt; call sites pass a step until those defaults move to the scale.
