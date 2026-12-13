import Foundation
import Observation

// MARK: - YouTubePlaylistMembership

/// Which of the user's playlists hold one video, for a menu that adds the
/// video to a playlist or, for a checked one, removes it. Shared by the video
/// context menu and the player bar's Save to Playlist button and gear menu.
///
/// Watch Later comes first in every such list. For the video playing, its
/// checkmark and toggle are the player's own, which the player bar's Watch
/// Later button shows too, so the two always agree.
@MainActor
@Observable
final class YouTubePlaylistMembership {
    /// The latest list for `videoId`, without Watch Later; kept while a newer
    /// one loads, since an open menu doesn't redraw.
    private(set) var options: [AddToPlaylistOption]?
    /// Watch Later's checkmark from the latest list for `videoId`; nil until
    /// one loads.
    private(set) var listedInWatchLater: Bool?
    private(set) var didFail = false
    private(set) var videoId: String?
    /// Only the latest load's result is kept, so a load for a new video is
    /// never dropped behind one still running for the previous video.
    private var latestLoad = 0

    private let actions: YouTubeVideoActions

    init(actions: YouTubeVideoActions = .shared) {
        self.actions = actions
    }

    /// Loads the lists for `video`. When `player` plays it, Watch Later's
    /// checkmark from the list goes to the player too: a Google account's
    /// player doesn't know it otherwise.
    func load(for video: YouTubeVideo, player: YouTubePlayerService? = nil) async {
        if video.videoId != self.videoId {
            // Another video's checkmarks would be wrong.
            self.options = nil
            self.listedInWatchLater = nil
            self.didFail = false
            self.videoId = video.videoId
        }
        self.latestLoad += 1
        let load = self.latestLoad
        let watchLaterEdits = player?.watchLaterEdits
        do {
            let saveOptions = try await self.actions.saveOptions(for: video)
            guard load == self.latestLoad else { return }
            self.options = saveOptions.playlists
            // A list that leaves Watch Later out doesn't say the video isn't
            // there; Watch Later still shows, unchecked.
            self.listedInWatchLater = saveOptions.isInWatchLater ?? false
            if let player, let watchLaterEdits, let isInWatchLater = saveOptions.isInWatchLater {
                player.adoptWatchLater(isInWatchLater, videoId: video.videoId, editsAtRead: watchLaterEdits)
            }
            self.didFail = false
        } catch is CancellationError {
            // Closing the menu cancels the load; the next open tries again.
        } catch {
            guard load == self.latestLoad else { return }
            DiagnosticsLogger.ui.error("Failed to load YouTube playlists: \(error.localizedDescription)")
            // A list from an earlier load stays usable.
            self.didFail = self.options == nil
        }
    }

    /// The list's entries for `video`: Watch Later first, then the user's
    /// playlists. Before the playlists load, the video playing still has
    /// Watch Later (the player knows it); another video has nothing yet.
    func entries(for video: YouTubeVideo, player: YouTubePlayerService?) -> [YouTubeSaveEntry] {
        var entries: [YouTubeSaveEntry] = []
        if let isInWatchLater = self.isInWatchLater(video, player: player) {
            entries.append(.watchLater(isChecked: isInWatchLater))
        }
        if self.videoId == video.videoId, let options = self.options {
            entries += options.map(YouTubeSaveEntry.playlist)
        }
        return entries
    }

    /// Adds the video to the entry's playlist or, for a checked one, takes it
    /// off. Goes by the checkmark the entry showed: an open menu isn't
    /// redrawn, and the state may have changed since it was.
    func pick(_ entry: YouTubeSaveEntry, for video: YouTubeVideo, player: YouTubePlayerService?) async {
        switch entry.target {
        case .watchLater:
            await self.setWatchLater(!entry.isChecked, for: video, player: player)
        case let .playlist(option):
            await self.toggle(option, for: video)
        }
    }

    /// Adds the video to an unchecked playlist or removes it from a checked
    /// one, then flips the checkmark so the next open shows the change.
    func toggle(_ option: AddToPlaylistOption, for video: YouTubeVideo) async {
        let succeeded = if option.isSelected {
            await self.actions.removeFromPlaylist(video, playlistId: option.playlistId, title: option.title)
        } else {
            await self.actions.addToPlaylist(video, playlist: option)
        }
        guard succeeded, self.videoId == video.videoId else { return }
        self.options = self.options?.map { $0.playlistId == option.playlistId ? $0.withSelection(!option.isSelected) : $0 }
    }

    /// Watch Later's checkmark for `video`: the player's while it plays the
    /// video, so this entry and the player bar's button agree; otherwise the
    /// loaded list's. Nil while that hasn't loaded.
    private func isInWatchLater(_ video: YouTubeVideo, player: YouTubePlayerService?) -> Bool? {
        if let player, player.currentVideo?.videoId == video.videoId {
            return player.isInWatchLater
        }
        guard self.videoId == video.videoId else { return nil }
        return self.listedInWatchLater
    }

    /// Puts the video in Watch Later or takes it off: through the player while
    /// it plays the video, like its Watch Later button; otherwise directly.
    /// Either way the result is reported like any other edit in the list,
    /// also when the video was already where the person wanted it.
    private func setWatchLater(_ isInWatchLater: Bool, for video: YouTubeVideo, player: YouTubePlayerService?) async {
        if let player, player.currentVideo?.videoId == video.videoId {
            guard player.isInWatchLater != isInWatchLater else {
                self.actions.reportWatchLaterEdit(of: video, added: isInWatchLater, succeeded: true)
                return
            }
            let succeeded = await player.toggleWatchLater()
            self.actions.reportWatchLaterEdit(of: video, added: isInWatchLater, succeeded: succeeded)
            if succeeded, self.videoId == video.videoId {
                self.listedInWatchLater = isInWatchLater
            }
            return
        }
        if self.videoId == video.videoId, self.listedInWatchLater == isInWatchLater {
            self.actions.reportWatchLaterEdit(of: video, added: isInWatchLater, succeeded: true)
            return
        }
        let succeeded = if isInWatchLater {
            await self.actions.addToWatchLater(video)
        } else {
            await self.actions.removeFromWatchLater(video)
        }
        guard succeeded, self.videoId == video.videoId else { return }
        self.listedInWatchLater = isInWatchLater
    }
}
