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
