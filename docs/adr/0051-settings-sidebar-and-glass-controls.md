# ADR-0051: Settings in a Sidebar, and Glass for Secondary Controls

## Status

Accepted. Amended after [ADR-0052](0052-tabs-instead-of-a-sidebar.md): the
Settings window's panes moved from a sidebar to tabs in its toolbar, like
the main window's sections (below).

## Context

Kaset's main window uses Liquid Glass, but several surfaces kept the look of earlier macOS releases:

- The Settings window was a row of toolbar tabs, each a fixed 520pt-wide form.
- Secondary buttons on pages (playlist and artist headers, retry buttons, the pop-out placeholder) used `.bordered`.
- The customization sheet drew its items as bordered square tiles in rectangular strips.
- The music queue's side panel sat on `.regularMaterial`, next to a lyrics panel on glass.

## Decision

- **Settings has tabs in its toolbar, not a sidebar.** It first followed System Settings with a `NavigationSplitView`; once the main window lost its sidebar (ADR-0052), Settings took the main window's tab capsule instead (`ToolbarTabBar`, which takes any `ToolbarTab`: the main window's sections or a `SettingsPane`). `SettingsPane` lists the sections (General, Music, YouTube, Equalizer, Integrations, Intelligence, Extensions) as text tabs in one glass capsule in the middle of the toolbar, the selected one on the soft grey pill. Music and YouTube follow the app mode, and Intelligence needs Apple Intelligence; a selected pane that goes away falls back to General. The panes themselves stay grouped forms. The selected pane names the window (`navigationTitle`, for the Window menu), but the toolbar shows no title: the tab already names it on screen.
- **The seven tabs fit the 760pt window.** Centered, the capsule has 568pt beside the window buttons; English needs 588pt, and the longest language Kaset ships (Russian) 651pt. Narrower labels were not an option, and icons above labels would leave the main window's look, so the capsule may take the whole width past the window buttons (`SettingsLayout.tabBarMaxWidth`, 656pt): AppKit centers it while it fits, and otherwise starts it just past the window buttons, a little off center (10pt in English) rather than hiding a pane. Panes that still don't fit go into More, as the main window's tabs do. Each tab has the identifier `settings.<pane>`.
- **Secondary buttons on pages use `compatGlassButton()`**: `.glass` on macOS 26 and later, `.bordered` before. Buttons inside Settings forms keep the form's style, and the macOS 15 fallback views are untouched.
- **The customization sheet's items are glass capsules**, as the toolbar's own buttons are; its drop zones and toolbar strip are capsules too, and its buttons use the glass button styles.
- **The queue side panel is glass**, in the same rounded rectangle as the lyrics panel.
- **Glass only where something floats.** Content that scrolls with a page (the watch page's description, summary, live chat and lyrics panels) shares one quiet rounded well, not glass. A view inside a system popover adds no glass of its own, since the popover already draws it (the account switcher used to stack two). The music command bar and the YouTube Ask panel are Spotlight-style panels: plain (not interactive) glass, 26pt corners, a 20pt field.
- **System layouts for system states.** Sign-in placeholders and the login recovery state use `ContentUnavailableView`, as `ErrorView` does; the Extensions pane is a grouped form like the other panes.
- **Liquid Glass draws its own shadow.** Glass surfaces don't add one on macOS 26; `compatGlassFallbackShadow()` adds it on the material fallback only. Shadows on artwork stay.
- **The accent follows the user.** Interactive tints use `.tint` rather than `Color.accentColor` or a hard-coded blue, so a custom accent reaches them.
- **One hover treatment for cards.** Music cards lift their artwork on hover (round for artists), as Home's shelves do, through `cardHoverTracking()` and `cardArtworkHoverLift()`, with one hover tracker per card.

Everything goes through the `compatGlass…` helpers, so macOS 15 and the legacy UI switch keep their fallbacks.

## Consequences

- The Settings window is wider: a fixed 760pt, like System Settings, so forms don't stretch into long rows. Only its height can be changed.
- The Settings window uses the main window's unified toolbar, not a Settings scene's default preferences toolbar, which is sized for icons over labels and left the tab capsule in a tall band (`SettingsWindowToolbarStyle`, as well as the scene's `windowToolbarStyle`).
- Panes are addressed by `SettingsPane`; a new pane is a case there, and an eighth tab would need the width check in `SettingsPaneTests` to still pass (or go into More).
- A new page-level secondary button should use `compatGlassButton()`, not `.bordered`.
- A new floating surface uses `compatGlass` and, if it needs a shadow, `compatGlassFallbackShadow()`; content panels on a page stay off glass.
