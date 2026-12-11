import Foundation
import Observation

// MARK: - YouTubeVideoActions

/// Saves a YouTube video to Watch Later or to a playlist from its context
/// menu, and reports how it went in a toast over the YouTube pages.
///
/// Shared, since video cards sit on pushed pages that don't inherit the
/// YouTube store's environment. `YouTubeContentView` hands it the client.
@MainActor
@Observable
final class YouTubeVideoActions {
    static let shared = YouTubeVideoActions()

    /// A confirmation or failure shown over the YouTube pages.
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let isError: Bool
    }

    /// The client of the YouTube pages on screen.
    @ObservationIgnored var client: (any YouTubeClientProtocol)?

    /// The latest result; nil once dismissed.
    private(set) var toast: Toast?

    /// Bumped by every playlist edit and account change, so a menu that keeps
    /// one video's checkmarks (the player bar's) reloads them.
    private(set) var membershipGeneration = 0

    /// A video taken off a playlist, so that playlist's page can drop its card
    /// whichever menu removed it.
    struct PlaylistRemoval: Equatable {
        let id = UUID()
        let videoId: String
        let playlistId: String
    }

    private(set) var lastPlaylistRemoval: PlaylistRemoval?

    /// How long the playlists may take before the submenu offers a retry.
    private static let playlistLoadTimeout: Duration = .seconds(12)

    private enum PlaylistLoadError: Error {
        case noClient
        case timedOut
    }

    init(client: (any YouTubeClientProtocol)? = nil) {
        self.client = client
    }

    func saveToWatchLater(_ video: YouTubeVideo) async {
        await self.addToWatchLater(video)
    }

    /// Adds `video` to Watch Later; true once YouTube (or the Guest's
    /// library) accepted it.
    @discardableResult
    func addToWatchLater(_ video: YouTubeVideo) async -> Bool {
        await self.editWatchLater(video, adding: true)
    }

    /// Takes `video` off Watch Later; true once it's gone. The Watch Later
    /// page drops its card, as for any playlist.
    @discardableResult
    func removeFromWatchLater(_ video: YouTubeVideo) async -> Bool {
        await self.editWatchLater(video, adding: false)
    }

    private func editWatchLater(_ video: YouTubeVideo, adding: Bool) async -> Bool {
        guard let client = self.client else { return false }
        do {
            if adding {
                try await client.addToWatchLater(videoId: video.videoId)
            } else {
                try await client.removeFromWatchLater(videoId: video.videoId)
            }
            HapticService.toggle()
            self.reportWatchLaterEdit(of: video, added: adding, succeeded: true)
            return true
        } catch is CancellationError {
            return false
        } catch {
            if adding {
                DiagnosticsLogger.api.error("Failed to add a video to Watch Later: \(error.localizedDescription)")
            } else {
                DiagnosticsLogger.api.error("Failed to remove a video from Watch Later: \(error.localizedDescription)")
            }
            self.reportWatchLaterEdit(of: video, added: adding, succeeded: false)
            return false
        }
    }

    /// Reports a Watch Later edit, made here or by the player for the video
    /// it plays: a toast either way, and on success the checkmarks reload
    /// and, for a removal, the Watch Later page drops the card.
    func reportWatchLaterEdit(of video: YouTubeVideo, added: Bool, succeeded: Bool) {
        guard succeeded else {
            let message = added
                ? String(localized: "Couldn't add the video to Watch Later.")
                : String(localized: "Couldn't remove the video from the playlist.")
            self.toast = Toast(message: message, isError: true)
            return
        }
        self.membershipGeneration += 1
        if !added {
            self.lastPlaylistRemoval = PlaylistRemoval(videoId: video.videoId, playlistId: YouTubeSaveOptions.watchLaterPlaylistId)
        }
        let message = added
            ? String(localized: "Added to Watch Later")
            : String(localized: "Removed from \(String(localized: "Watch Later"))")
        self.toast = Toast(message: message, isError: false)
    }

    /// Adds `video` to `playlist`; true once YouTube accepted it.
    @discardableResult
    func addToPlaylist(_ video: YouTubeVideo, playlist: AddToPlaylistOption) async -> Bool {
        guard let client = self.client else { return false }
        do {
            try await client.addToPlaylist(videoId: video.videoId, playlistId: playlist.playlistId)
            self.membershipGeneration += 1
            HapticService.toggle()
            self.toast = Toast(message: String(localized: "Added to \(playlist.title)"), isError: false)
            return true
        } catch is CancellationError {
            return false
        } catch {
            DiagnosticsLogger.api.error("Failed to add a video to a playlist: \(error.localizedDescription)")
            self.toast = Toast(message: String(localized: "Couldn't add the video to the playlist."), isError: true)
            return false
        }
    }

    /// Removes `video` from a playlist; true once YouTube accepted it.
    @discardableResult
    func removeFromPlaylist(_ video: YouTubeVideo, playlistId: String, title: String) async -> Bool {
        guard let client = self.client else { return false }
        do {
            try await client.removeFromPlaylist(videoId: video.videoId, playlistId: playlistId)
            self.membershipGeneration += 1
            self.lastPlaylistRemoval = PlaylistRemoval(videoId: video.videoId, playlistId: playlistId)
            HapticService.toggle()
            self.toast = Toast(message: String(localized: "Removed from \(title)"), isError: false)
            return true
        } catch is CancellationError {
            return false
        } catch {
            DiagnosticsLogger.api.error("Failed to remove a video from a playlist: \(error.localizedDescription)")
            self.toast = Toast(message: String(localized: "Couldn't remove the video from the playlist."), isError: true)
            return false
        }
    }

    /// Whether the user can take videos off `playlistId`: Watch Later, or a
    /// playlist the Save dialog offers for one of its videos (their own and
    /// collaborative ones; not playlists saved from others, nor Liked Videos).
    func canEditPlaylist(_ playlistId: String, sampleVideo: YouTubeVideo) async -> Bool {
        if YouTubeSaveOptions.isWatchLater(playlistId) {
            return true
        }
        guard playlistId != "LL" else { return false }
        let options = try? await self.playlistOptions(for: sampleVideo)
        return options?.contains { $0.playlistId == playlistId } ?? false
    }

    /// The user's playlists for `video`, without Watch Later, which menus
    /// offer on its own. Gives up after a while so the submenu can retry.
    func playlistOptions(for video: YouTubeVideo) async throws -> [AddToPlaylistOption] {
        try await self.saveOptions(for: video).playlists
    }

    /// YouTube's Save dialog for `video` (the Guest's library answers the
    /// same way), with Watch Later taken out of the list wherever it is.
    /// Gives up after a while so the submenu can retry.
    func saveOptions(for video: YouTubeVideo) async throws -> YouTubeSaveOptions {
        guard let client = self.client else { throw PlaylistLoadError.noClient }
        let videoId = video.videoId
        let menu = try await withThrowingTaskGroup(of: AddToPlaylistMenu.self) { group in
            group.addTask {
                try await client.getAddToPlaylistOptions(videoId: videoId)
            }
            group.addTask {
                try await Task.sleep(for: Self.playlistLoadTimeout)
                throw PlaylistLoadError.timedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
        return YouTubeSaveOptions(menu)
    }

    /// Makes menus reload their checkmarks, after the account changes.
    func invalidateMembership() {
        self.membershipGeneration += 1
    }

    /// Shows a message over the YouTube pages that isn't about a video's
    /// menu: a link that has nothing to open in YouTube Only (ADR-0059).
    func showToast(message: String, isError: Bool) {
        self.toast = Toast(message: message, isError: isError)
    }

    func clearToast(id: UUID) {
        if self.toast?.id == id {
            self.toast = nil
        }
    }
}

// MARK: - YouTubeSaveOptions

/// The Save dialog for one video: whether Watch Later holds it, and the
/// user's other playlists.
struct YouTubeSaveOptions: Equatable {
    /// YouTube's fixed Watch Later playlist.
    static let watchLaterPlaylistId = "WL"

    /// Whether `playlistId` is Watch Later, with or without the "VL" prefix
    /// of its browse ID.
    static func isWatchLater(_ playlistId: String) -> Bool {
        playlistId == self.watchLaterPlaylistId || playlistId == "VL" + self.watchLaterPlaylistId
    }

    /// Watch Later's checkmark; nil when the dialog didn't list it.
    let isInWatchLater: Bool?
    /// The user's playlists, in YouTube's order, without Watch Later.
    let playlists: [AddToPlaylistOption]

    /// Splits Watch Later off a dialog, which lists it first, though not
    /// always and possibly twice.
    init(_ menu: AddToPlaylistMenu) {
        let watchLater = menu.options.filter { Self.isWatchLater($0.playlistId) }
        self.isInWatchLater = watchLater.isEmpty ? nil : watchLater.contains(where: \.isSelected)
        self.playlists = menu.options.filter { !Self.isWatchLater($0.playlistId) }
    }
}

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

// MARK: - YouTubeSaveEntry

/// One entry of a Save to Playlist list: Watch Later, or one of the user's
/// playlists.
struct YouTubeSaveEntry: Identifiable, Equatable {
    enum Target: Equatable {
        case watchLater
        case playlist(AddToPlaylistOption)
    }

    let target: Target
    let title: String
    let isChecked: Bool

    var id: String {
        switch self.target {
        case .watchLater: YouTubeSaveOptions.watchLaterPlaylistId
        case let .playlist(option): option.playlistId
        }
    }

    /// A checkmark on an entry that holds the video; otherwise the entry's
    /// own symbol.
    var systemImage: String {
        guard !self.isChecked else { return "checkmark.circle.fill" }
        return self.target == .watchLater ? "clock" : "list.and.film"
    }

    static func watchLater(isChecked: Bool) -> Self {
        Self(target: .watchLater, title: String(localized: "Watch Later"), isChecked: isChecked)
    }

    static func playlist(_ option: AddToPlaylistOption) -> Self {
        Self(target: .playlist(option), title: option.title, isChecked: option.isSelected)
    }
}

extension AddToPlaylistOption {
    /// The same playlist, marked as holding the video or not.
    func withSelection(_ isSelected: Bool) -> Self {
        Self(
            playlistId: self.playlistId,
            title: self.title,
            subtitle: self.subtitle,
            thumbnailURL: self.thumbnailURL,
            isSelected: isSelected,
            privacyStatus: self.privacyStatus
        )
    }
}
