import SwiftUI

// MARK: - IPadPlayerBarCoverage

/// What the iPad's player bar offers for the video on its page, so the video's own controls leave
/// out only what the bar has (`PlayerOverlay`'s `controlsOnBar`). The bar's items call the same
/// player as the video's controls, so either does the same for both of the iPad's players.
@MainActor
enum IPadPlayerBarCoverage {
    /// Whether the bar shows `item`, on the bar or in its gear menu while the gear is on the bar.
    /// AirPlay counts on the bar only: the gear can't open the system's picker.
    static func shows(_ item: YouTubePlayerBarItem) -> Bool {
        guard !YouTubePlayerBar.leftOutOnIPad.contains(item) else { return false }
        let layout = SettingsManager.shared.youtubePlayerBar
        guard let area = layout.area(of: item) else { return false }
        guard area == .settingsMenu else { return true }
        return item != .airPlay && layout.area(of: .settingsMenu) != nil
    }
}
