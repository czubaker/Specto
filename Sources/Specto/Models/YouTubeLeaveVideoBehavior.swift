import Foundation

/// What a playing YouTube video does when the user leaves its watch page
/// (Settings → YouTube → When You Leave a Playing Video). A paused video
/// stops in every case, as it always did (ADR-0073).
enum YouTubeLeaveVideoBehavior: String, CaseIterable, Identifiable {
    /// Keeps playing in the player bar's leading slot, like the mini player
    /// on a phone.
    case shrinkIntoPlayerBar
    /// Keeps playing in the floating video window.
    case popOutToWindow
    /// Stops playback.
    case stop

    /// For a user who never chose: the video stays in the main window.
    static let standard: Self = .shrinkIntoPlayerBar

    var id: String {
        self.rawValue
    }

    var displayName: String {
        switch self {
        case .shrinkIntoPlayerBar: String(localized: "Shrink into Player Bar")
        case .popOutToWindow: String(localized: "Pop Out to a Window")
        case .stop: String(localized: "Stop")
        }
    }

    /// The stored choice, or what the earlier "Pop Out Video When Navigating
    /// Away" toggle said: on pops out, off stops. With neither stored, the
    /// standard choice.
    static func load(stored: String?, legacyPopOut: Bool?) -> Self {
        if let stored, let behavior = Self(rawValue: stored) {
            return behavior
        }
        switch legacyPopOut {
        case true?: return .popOutToWindow
        case false?: return .stop
        case nil: return .standard
        }
    }
}
