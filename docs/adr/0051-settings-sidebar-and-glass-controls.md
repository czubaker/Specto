# ADR-0051: Settings in a Sidebar, and Glass for Secondary Controls

## Status

Accepted

## Context

Kaset's main window uses Liquid Glass, but several surfaces kept the look of earlier macOS releases:

- The Settings window was a row of toolbar tabs, each a fixed 520pt-wide form.
- Secondary buttons on pages (playlist and artist headers, retry buttons, the pop-out placeholder) used `.bordered`.
- The customization sheet drew its items as bordered square tiles in rectangular strips.
- The music queue's side panel sat on `.regularMaterial`, next to a lyrics panel on glass.

## Decision

- **Settings is a `NavigationSplitView`.** `SettingsPane` lists the sections (General, Music, YouTube, Equalizer, Integrations, Intelligence, Extensions) in a sidebar, as System Settings does. Music and YouTube follow the app mode, and Intelligence needs Apple Intelligence; a selected pane that goes away falls back to General. The panes themselves stay grouped forms. The sidebar has no toggle and opens again if it is dragged shut: the window is the size of its sections.
- **Secondary buttons on pages use `compatGlassButton()`**: `.glass` on macOS 26 and later, `.bordered` before. Buttons inside Settings forms keep the form's style, and the macOS 15 fallback views are untouched.
- **The customization sheet's items are glass capsules**, as the toolbar's own buttons are; its drop zones and toolbar strip are capsules too, and its buttons use the glass button styles.
- **The queue side panel is glass**, in the same rounded rectangle as the lyrics panel.

Everything goes through the `compatGlass…` helpers, so macOS 15 and the legacy UI switch keep their fallbacks.

## Consequences

- The Settings window is wider: a fixed 760pt, like System Settings, so forms don't stretch into long rows. Only its height can be changed.
- Settings has no tab order to keep stable any more; panes are addressed by `SettingsPane`.
- A new page-level secondary button should use `compatGlassButton()`, not `.bordered`.
