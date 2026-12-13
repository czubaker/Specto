import SwiftUI

// MARK: - YouTubePlaylistMembershipItems

/// Menu items for Watch Later, first, then the user's playlists: each toggles
/// whether it holds the video, with a checkmark on the ones that do. For the
/// video playing, Watch Later is the player's own, as on its button.
struct YouTubePlaylistMembershipItems: View {
    let video: YouTubeVideo
    let membership: YouTubePlaylistMembership
    let player: YouTubePlayerService

    var body: some View {
        ForEach(self.membership.entries(for: self.video, player: self.player)) { entry in
            Button {
                Task { await self.membership.pick(entry, for: self.video, player: self.player) }
            } label: {
                Label(entry.title, systemImage: entry.systemImage)
            }
        }
        if let options = self.membership.options, self.membership.videoId == self.video.videoId {
            if options.isEmpty {
                Label(String(localized: "No Playlists"), systemImage: "list.and.film")
            }
        } else if self.membership.didFail {
            Button {
                Task { await self.membership.load(for: self.video, player: self.player) }
            } label: {
                Label(String(localized: "Retry Loading Playlists"), systemImage: "arrow.clockwise")
            }
        } else {
            Label(String(localized: "Loading Playlists…"), systemImage: "hourglass")
        }
    }
}
