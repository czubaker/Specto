import SwiftUI

// MARK: - YouTubeTabPageTitle

/// The title at the top of a tab's page (Home, Subscriptions, Watch Later,
/// History, Playlists, Liked Videos), shown only while the tab isn't in the
/// tab bar: a page opened from the account menu's hidden tabs is named by
/// nothing else, and a tab in the bar already names it.
struct YouTubeTabPageTitle: View {
    let tab: YouTubeNavigationItem

    @State private var settings = SettingsManager.shared

    var body: some View {
        if !self.settings.youtubeTabs.isVisible(self.tab) {
            Text(self.tab.displayName)
                .font(.title.bold())
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

extension View {
    /// Puts the tab's page title, while the tab isn't in the bar, above this
    /// content.
    func youtubeTabPageTitle(_ tab: YouTubeNavigationItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            YouTubeTabPageTitle(tab: tab)
            self
        }
    }
}
