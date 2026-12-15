# ADR-0081: One Home on Mac, iPad and iPhone, a pinch that zooms, and the video from edge to edge on the Mac

## Status

Accepted on 2026-12-14. The Mac's Home, its Settings and the video page were looked at in a
packaged debug build on macOS 27: Home with a mock feed (the debug build is signed out, and a
Guest's Home has no recommendations to put buttons over), the video page with a real video. The
iPhone and iPad build; their screens have not been seen. macOS 15 has not been seen. The Mac's
pinch was driven with made-up magnify events sent to the debug build (a small one does nothing,
larger ones step once or more each way, none over the toolbar), not with fingers on a trackpad;
the iPad's tap guard is covered by unit tests and has not been tried with fingers.

It takes over from [ADR-0079](0079-home-layout-on-iphone.md) where the two differ: the default
order, where the buttons sit, what a picked category replaces, and how the picked button looks.

## Context

The user compared the three apps and asked for two things the mobile apps did better to come to
the Mac, and then for the result to be the same everywhere.

- **Home.** The Mac's Home stacked Continue Watching, every shelf and a rail per topic, and
  only then the recommendations: several screens of rails before the feed. The iPhone and iPad
  had the parts in an order of the user's choice with the categories as a row of buttons
  (ADR-0079), but the row came first, alone under the top bar, moved to the top of the page when
  a category was picked, and the picked button took the accent colour, louder than the selected
  tab for what is a filter under it.
- **The video page.** On the iPad's wide page the video runs from the window's left edge to its
  right. On the Mac it sat 16 pt inside the window with rounded corners.

## Decision

### Home

- **One model for the three apps.** `HomePart`, `HomeLayout` and `HomeCategory`
  (`Sources/Specto/Models/HomeLayout.swift`) and `HomeTopics`
  (`Sources/Specto/ViewModels/YouTube`) are compiled for the Mac, the iPad and the iPhone. Each
  platform keeps its own stored keys: the mobile apps' `settings.mobile.youtube.home.*`
  (`SettingsManager+Mobile.swift`), the Mac's `settings.youtube.home.*` (`MacHomeSettings`).
- **The order is Continue Watching, the categories, the recommendations**
  (`HomePart.standardOrder`), on every platform. The mobile apps had the categories first. Only
  an order somebody chose is ever stored, so a device with none stored takes the new order and a
  stored one stays.
- **As buttons, the categories belong to the recommendations.** `HomeLayout` puts the row right
  above the grid it narrows, wherever Categories is in the order, so it is never alone under the
  toolbar. A picked category replaces what is below the row; what is above it, and the row
  itself, stay where they are, so the row doesn't move under the pointer or the finger. All is
  first and brings the feed back.
- **As rows, Home is what it was**: each category a rail of videos, where Settings puts
  Categories. Buttons need a feed to go back to, so a Home with no recommendations (the
  Guest's) keeps rows whatever the setting says.
- **The picked button is grey, not the accent** (`ChoiceChip`, one view for the three apps and
  for YouTube Music Search's filter row on the mobile apps): the same glass under a grey wash,
  a step stronger than the tab bar's selected pill. The wash is drawn on the glass rather than
  as its tint, which an inactive window faded until the pick didn't read.
- **With buttons, Home asks for no topic's videos until one is picked.**
  `YouTubeHomeViewModel` takes `loadsTopicRailsUpFront`; a Home that offers buttons answers no,
  and the topics stay queued. A launch then makes two requests fewer (the first two topics'
  browses), and the six more the rails asked for as they scrolled into view are never made
  unless their buttons are picked. Rows turned on later load the queue on demand, and a Home
  with nothing else still falls back to the topics.
- **Settings › YouTube › Home on the Mac** has each part's switch, arrows to move it, and
  Categories as Buttons, as the mobile Settings has had.
- **A tour step at the buttons**, `homeCategories`, revision 1.10.0: Home is the first page
  people see and it now opens differently, so people updating are shown the row once, as
  `channelFilters` shows a channel's filter chip. It waits for a Home that has the row; the
  Guest's Home has none. The Mac's catalog only; the iPad's tour gets its own step.

### A pinch zooms the grids

- **One modifier, `youtubeGridZoomPinch`, on the Mac and the iPad**, with one rule for the
  steps (`YouTubeGridZoomPinchSteps`): a step each time the fingers have spread or closed by a
  quarter since the last one. On the Mac it is on the YouTube pages' container, enabled where
  Zoom In and Zoom Out are; on the iPad it is on each grid, as before.
- **The Mac reads the trackpad's magnify events** in a local event monitor and passes every one
  on (`YouTubeGridZoomTrackpadPinch`); the iPad uses SwiftUI's `MagnifyGesture` beside the
  page's own gestures. Scrolling is another kind of event on the Mac and another recognizer on
  the iPad, so neither changes.
- **A tap that lands during a pinch, or within 350 ms of its end, opens nothing**
  (`YouTubeGridZoomPinchTaps`, asked by the mobile `AppRouter` before it opens a video or a
  page). On the iPad a finger resting on a card through a pinch ended as a tap when it lifted,
  and the card opened its video.

### The video page on the Mac

- **The video fills the page's width, with square corners, from the toolbar's bottom edge.**
  The title, description, comments and the side column keep their 16 pt inset.
- **Its height is 16:9 up to what the page leaves above the player bar**
  (`YouTubeWatchVideoBand`), with black beside the video in a wide, short window, as the iPad's
  page and full view do. Without the cap a 16:9 video across a wide window ran off the window's
  bottom. The page's height is its size plus the bottom safe area inset: the player bar is that
  inset, and adding it back gives the same number whichever bar shows (708 pt both ways in a
  760 pt window, measured), so the video doesn't resize when the controls move onto it.
- **No setting.** Nothing found asks for the old inset back.

While the player's page loads, black stands over it. WebKit draws the page white until YouTube's own has painted, about two seconds, and with the video from edge to edge that was a white band across the window. The cover is a view in the Mac's `YouTubeWatchView`, over the surface, and lifts when the player first reports the video's media (`isPlaybackLoading` with no duration yet, and never during an advertisement). The player's loading wait ends by itself after fifteen seconds, so a page that never gets to its media, and shows a message of YouTube's instead, is uncovered then. Making the web view draw no background was tried first and dropped: the picture stayed black while the video played.

## Consequences

- A tap on a card within a third of a second after a pinch is lost. Nobody taps that soon on
  purpose after lifting two fingers.

- People with the mobile apps' old default see Home rearranged after updating: Continue
  Watching first, then the buttons. Anyone who had ordered Home themselves keeps their order,
  but buttons now sit above the recommendations wherever Categories is.
- With buttons, a category that used to have its rail loaded at launch now loads when picked.
- Not Interested works in a picked category's grid too: the model records the card and
  `withoutDismissed` keeps it out of lists the model doesn't hold.
- The Mac's row uses the rails' paging arrows (`CarouselShelf`), which are taller than the
  buttons. The mobile apps keep their own scrolling row (`GlassChoiceRow`) around the shared
  button.
- With scroll bars always shown (a mouse attached, or the system setting), the video stops at
  the scroller, about 15 pt short of the window's right edge, as every page's content does.
- The ambient backdrop no longer shows beside the video, only above it under the toolbar and
  behind the rest of the page.
