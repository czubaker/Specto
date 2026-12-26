import Foundation

// MARK: - QueueDisplayMode

/// Display mode for the playback queue panel.
enum QueueDisplayMode: String, Codable, CaseIterable {
    case popup
    case sidepanel

    var displayName: String {
        switch self {
        case .popup: "Popup"
        case .sidepanel: "Side Panel"
        }
    }
}
