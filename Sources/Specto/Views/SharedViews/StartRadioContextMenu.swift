import SwiftUI

// MARK: - StartRadioContextMenu

/// Shared context menu item for starting radio from a song.
@MainActor
enum StartRadioContextMenu {
    /// Creates a context menu button for starting radio based on a song.
    /// Starts playing the song and loads similar songs in the background; on
    /// the song already playing, it only replaces what comes next.
    static func menuItem(for song: Song, queueEntryID: UUID? = nil, playerService: PlayerService) -> some View {
        Button {
            let intent = playerService.beginRadioPlaybackIntent(for: song, queueEntryID: queueEntryID)
            Task {
                await playerService.startRadio(song: song, queueEntryID: queueEntryID, intent: intent)
            }
        } label: {
            Label(String(localized: "Start Radio"), systemImage: "dot.radiowaves.left.and.right")
        }
    }
}
