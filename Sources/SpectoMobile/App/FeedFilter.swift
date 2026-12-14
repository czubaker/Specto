import SwiftUI

// Home's parts, their order and the category buttons are the Mac's too: `HomePart`, `HomeLayout`
// and `HomeCategory` in `Sources/Specto/Models/HomeLayout.swift`, `HomeTopics` in
// `Sources/Specto/ViewModels/YouTube`. The iPhone and iPad app keeps its own stored keys
// (`SettingsManager+Mobile.swift`).

extension [YouTubeVideo] {
    /// These videos as a feed shows them: without the ones only a channel's paying members can
    /// watch, while Settings leaves those out. Read in a view's body, so the setting redraws it.
    @MainActor var forFeed: [YouTubeVideo] {
        SettingsManager.shared.hidesMembersOnlyVideos ? self.filter { !$0.isMembersOnly } : self
    }
}
