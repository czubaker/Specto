# ADR-0067: The Specto tour: first launch, and what an update changed

## Status

Accepted.

## Context

Specto opened straight onto Home. Nothing showed a new person that one window holds two apps
(YouTube Music and YouTube), where the switch between them is, where the tabs, Search and the player
are, or that the account menu holds Settings and the customization. Someone who doesn't want to
learn an app would miss most of it. After an update, What's New listed changes in prose, but
nothing showed where a changed control now is.

The maintainer asked for:

- a short, visual guide on the very first launch, shown once, with a way to skip it;
- after an update that changes the interface, being shown what changed;
- this to be a standing rule for future changes.

## Decision

- **A welcome card, then popovers on the real controls.** The first launch shows a welcome card
  (`TourWelcomeView`) over the main window: what Specto is, YouTube Music ⇄ YouTube, a row of what
  it can do (Lyrics, Mini Player, Equalizer, AirPlay, Extensions, Scrobbling), then **Show Me
  Around** or **Skip Tour**. Show Me Around opens a popover on each control in turn: the source
  switch, the tabs, Search, the account menu, and the player bar. Each popover has a symbol, one or
  two lines, the shortcut as key caps, "2 of 5", **Next** (Return), and **Skip Tour** (Escape).
  Popovers point at the controls themselves, so nothing has to be matched up with a drawing, and
  they are the system's own (`.popover`), so they look and behave like macOS.
- **Once.** The tour state lives in UserDefaults (`TourProgressStore`). A step is done when its
  popover's button is clicked or it is closed inside Specto. Switching to another app also closes a
  popover, but that doesn't count: the step comes back when Specto is active again. Skip Tour drops
  every step. The welcome card stays
  due until it's answered: quitting with it up brings it back next time, not the popovers.
  Help → Specto Tour runs the whole tour again.
- **A step waits for its control.** A step shows only while its control is on screen
  (`.tourAnchor(_:)` reports it), Specto is the active app, and nothing else holds the window: a
  sheet, sign-in, the command bar, or startup. A step whose control isn't there stays pending,
  across launches too, and doesn't hold back the others. Nothing plays on a first launch, so the
  player bar's step comes up the first time something plays.
- **Order.** Of the steps whose controls are on screen, the first in the catalog shows next. A
  step whose popover a hold or its control going away took down comes back first.
- **The first launch is a fresh install.** The app reads its preferences domain before anything at
  launch writes to it (the first stored property of `SpectoApp`). An empty domain means a first
  launch. A first launch also counts the release's What's New as seen: there is nothing new to a
  new person.
- **People who used Specto before the tour don't get it.** They know the controls. Help → Specto
  Tour is there for them.
- **Updates show what changed.** Each step has a `revision`: the release that added its control or
  last changed it (nil for controls unchanged since the tour began). The tour remembers the last
  release the person ran. After an update it queues the steps whose revision falls after that
  release and no later than the running one. Those popovers carry "New in 1.5". For someone
  updating from before the tour, the newest What's New they saw stands in for the last release.
  What's New's sheet still lists the release notes; the popovers wait until it closes.
- **The rule.** AGENTS.md says that a change to a control people use updates or adds its step and
  sets its revision.

## Consequences

- New people see the main controls in under a minute, on the real window. Steps for controls that
  aren't on screen yet come up later, in context.
- Every interface change carries a small extra task: a step's copy, its revision, and its strings
  in every language.
- UI tests run without the tour (`UITestConfig.isUITestMode`).
- Toolbar items in an overflow menu (a very narrow window) have no popover. Their steps wait until
  the window is wide enough to show them.

## iPad (2026-12-14)

The iPad app runs the same tour in a window with the Mac's player bar, where the Mac's controls
are: the source switch, the tabs, Search, the account menu and the player bar. It compiles the
Mac's `AppTour`, `TourAnchor+View` and `WhatsNewVersionStore`. The Mac's AppKit parts of `AppTour`
are left out there, and `AppTour.shared` takes the iPad's steps (`IPadTourCatalog` in
`Sources/SpectoMobile/iPad/IPadTour.swift`).

- **Its own steps.** They are the Mac's where the control does the same. The account menu and
  the player bar are described in the iPad's words: the iPad has no Guest, and you touch and hold
  the bar where the Mac right-clicks it. The welcome card is the iPad's own and lists what the iPad
  has.
- **Its own revisions.** The planner compares a step's `revision` with the running app's version,
  and on the iPad that is the mobile app's (`MARKETING_VERSION` in `Config/Mobile.xcconfig`). The
  iPad's tour starts in 0.1.1, so its steps have no revision. A later change to one of these
  controls sets its step's revision to the mobile release it ships in.
- **Everyone with the app sees it once.** An iPad counts as a first launch until its tour has run
  once: the tour is new there to everyone.
- **More holds.** The tour waits for a tab's first page. It also waits while the video's page, full
  screen, a sheet, or the bell's list is up, while something plays, and while the window is
  narrow. The window's top bar is drawn on every page, so only the selected tab's first page
  carries the anchors, and one popover opens at a time.
- **A second between steps.** iPadOS opens no popover from a toolbar item while the one before it
  there is still closing, and SwiftUI reports the new one as closed, which counted its step as seen.
  The iPad's `AppTour.shared` waits a second between steps; the Mac's waits 450 ms.
- **Help → Specto Tour** is in the iPad's menu bar too. It goes back to the tab's first page and
  starts the tour again.

