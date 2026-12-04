import Foundation

// MARK: - GuestLibrary + YouTube

/// The Guest's YouTube library: liked videos, Watch Later, subscriptions,
/// playlists, and watch history with where each video stopped (ADR-0069).
extension GuestLibrary {
    // MARK: - Metadata hints

    /// Remembers what a video looks like, for mutations that only carry its ID.
    func rememberVideo(_ video: YouTubeVideo) {
        let stored = GuestVideo(video)
        guard !stored.isPlaceholder else { return }
        self.videoHints.remember(stored, id: video.videoId)
    }

    func rememberVideos(_ videos: some Sequence<YouTubeVideo>) {
        for video in videos {
            self.rememberVideo(video)
        }
    }

    func rememberChannel(_ channel: YouTubeChannel) {
        self.channelHints.remember(channel, id: channel.channelId)
    }

    func rememberVideoPlaylist(_ playlist: YouTubePlaylist) {
        self.videoPlaylistHints.remember(playlist, id: Self.barePlaylistId(playlist.playlistId))
    }

    func videoHint(videoId: String) -> GuestVideo? {
        self.videoHints[videoId]
    }

    func channelHint(channelId: String) -> YouTubeChannel? {
        self.channelHints[channelId]
    }

    func videoPlaylistHint(id: String) -> YouTubePlaylist? {
        self.videoPlaylistHints[Self.barePlaylistId(id)]
    }

    // MARK: - Ratings

    func youTubeRating(videoId: String) -> YouTubeRating {
        let snapshot = self.youTubeSnapshot
        if snapshot.likedVideos.contains(where: { $0.video.videoId == videoId }) {
            return .like
        }
        if snapshot.dislikedYouTubeVideoIds.contains(videoId) {
            return .dislike
        }
        return .none
    }

    var likedVideos: [YouTubeVideo] {
        self.youTubeSnapshot.likedVideos.map { $0.video.video() }
    }

    func setYouTubeRating(_ rating: YouTubeRating, video: GuestVideo) {
        self.changeLibrary { snapshot, date in
            let videoId = video.videoId
            snapshot.likedVideos.removeAll { $0.video.videoId == videoId }
            snapshot.dislikedYouTubeVideoIds.removeAll { $0 == videoId }
            switch rating {
            case .like:
                snapshot.likedVideos.insert(GuestVideoEntry(video: video, addedAt: date), at: 0)
            case .dislike:
                snapshot.dislikedYouTubeVideoIds.insert(videoId, at: 0)
            case .none:
                break
            }
            return true
        }
    }

    // MARK: - Watch Later

    var watchLaterVideos: [YouTubeVideo] {
        let percents = self.watchedPercents
        return self.youTubeSnapshot.watchLater.map { $0.video.video(watchedPercent: percents[$0.video.videoId]) }
    }

    func isInWatchLater(videoId: String) -> Bool {
        self.youTubeSnapshot.watchLater.contains { $0.video.videoId == videoId }
    }

    func addToWatchLater(_ video: GuestVideo) {
        self.changeLibrary { snapshot, date in
            guard !snapshot.watchLater.contains(where: { $0.video.videoId == video.videoId }) else { return false }
            snapshot.watchLater.insert(GuestVideoEntry(video: video, addedAt: date), at: 0)
            return true
        }
    }

    @discardableResult
    func removeFromWatchLater(videoId: String) -> Bool {
        self.changeLibrary { snapshot, _ in
            let before = snapshot.watchLater.count
            snapshot.watchLater.removeAll { $0.video.videoId == videoId }
            return snapshot.watchLater.count != before
        }
    }

    // MARK: - Subscriptions

    var channels: [YouTubeChannel] {
        self.youTubeSnapshot.channels.map(\.channel)
    }

    func isSubscribed(channelId: String) -> Bool {
        self.youTubeSnapshot.channels.contains { $0.channelId == channelId }
    }

    func subscribe(channel: YouTubeChannel) {
        self.changeLibrary { snapshot, date in
            snapshot.channels.removeAll { $0.channelId == channel.channelId }
            snapshot.channels.insert(GuestChannel(channel, subscribedAt: date), at: 0)
            return true
        }
    }

    @discardableResult
    func unsubscribe(channelId: String) -> Bool {
        self.changeLibrary { snapshot, _ in
            let before = snapshot.channels.count
            snapshot.channels.removeAll { $0.channelId == channelId }
            return snapshot.channels.count != before
        }
    }

    // MARK: - Own playlists

    var videoPlaylists: [GuestVideoPlaylist] {
        self.youTubeSnapshot.videoPlaylists
    }

    func videoPlaylist(id: String) -> GuestVideoPlaylist? {
        let id = GuestPlaylistID.normalized(id)
        return self.youTubeSnapshot.videoPlaylists.first { $0.id == id }
    }

    @discardableResult
    func createVideoPlaylist(title: String, videos: [GuestVideo]) -> String {
        let id = GuestPlaylistID.make()
        self.changeLibrary { snapshot, date in
            let entries = videos.map { Self.makeVideoEntry($0, at: date) }
            let playlist = GuestVideoPlaylist(id: id, title: title, createdAt: date, updatedAt: date, entries: entries)
            snapshot.videoPlaylists.insert(playlist, at: 0)
            return true
        }
        return id
    }

    @discardableResult
    func deleteVideoPlaylist(id: String) -> Bool {
        let id = GuestPlaylistID.normalized(id)
        return self.changeLibrary { snapshot, _ in
            let before = snapshot.videoPlaylists.count
            snapshot.videoPlaylists.removeAll { $0.id == id }
            return snapshot.videoPlaylists.count != before
        }
    }

    @discardableResult
    func addVideo(_ video: GuestVideo, toVideoPlaylist id: String) -> Bool {
        self.changeVideoPlaylist(id: id) { playlist, date in
            playlist.entries.append(Self.makeVideoEntry(video, at: date))
            return true
        }
    }

    /// Removes the first occurrence of the video, as YouTube's Save dialog does.
    @discardableResult
    func removeVideo(videoId: String, fromVideoPlaylist id: String) -> Bool {
        self.changeVideoPlaylist(id: id) { playlist, _ in
            guard let index = playlist.entries.firstIndex(where: { $0.video.videoId == videoId }) else { return false }
            playlist.entries.remove(at: index)
            return true
        }
    }

    private func changeVideoPlaylist(id: String, _ change: (inout GuestVideoPlaylist, Date) -> Bool) -> Bool {
        let id = GuestPlaylistID.normalized(id)
        return self.changeLibrary { snapshot, date in
            guard let index = snapshot.videoPlaylists.firstIndex(where: { $0.id == id }),
                  change(&snapshot.videoPlaylists[index], date)
            else { return false }
            snapshot.videoPlaylists[index].updatedAt = date
            return true
        }
    }

    private static func makeVideoEntry(_ video: GuestVideo, at date: Date) -> GuestVideoPlaylist.Entry {
        GuestVideoPlaylist.Entry(id: UUID().uuidString.lowercased(), video: video, addedAt: date)
    }

    // MARK: - Saved playlists

    var savedVideoPlaylists: [YouTubePlaylist] {
        self.youTubeSnapshot.savedVideoPlaylists.map(\.playlist)
    }

    func isSaved(videoPlaylistId playlistId: String) -> Bool {
        let id = Self.barePlaylistId(playlistId)
        return self.youTubeSnapshot.savedVideoPlaylists.contains { $0.playlistId == id }
    }

    func saveVideoPlaylist(_ playlist: YouTubePlaylist) {
        let id = Self.barePlaylistId(playlist.playlistId)
        self.changeLibrary { snapshot, date in
            snapshot.savedVideoPlaylists.removeAll { $0.playlistId == id }
            let stored = YouTubePlaylist(
                playlistId: id,
                title: playlist.title,
                channelName: playlist.channelName,
                videoCountText: playlist.videoCountText,
                thumbnailURL: playlist.thumbnailURL,
                firstVideoId: playlist.firstVideoId
            )
            snapshot.savedVideoPlaylists.insert(GuestSavedVideoPlaylist(stored, savedAt: date), at: 0)
            return true
        }
    }

    @discardableResult
    func removeSavedVideoPlaylist(id playlistId: String) -> Bool {
        let id = Self.barePlaylistId(playlistId)
        return self.changeLibrary { snapshot, _ in
            let before = snapshot.savedVideoPlaylists.count
            snapshot.savedVideoPlaylists.removeAll { $0.playlistId == id }
            return snapshot.savedVideoPlaylists.count != before
        }
    }

    static func barePlaylistId(_ playlistId: String) -> String {
        playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
    }

    // MARK: - Watch history

    var watchEntries: [GuestWatchEntry] {
        self.historySnapshot.videoEntries
    }

    /// How far each watched video got, for lists that show many at once.
    var watchedPercents: [String: Int] {
        var percents: [String: Int] = [:]
        for entry in self.historySnapshot.videoEntries where percents[entry.video.videoId] == nil {
            if let percent = entry.watchedPercent {
                percents[entry.video.videoId] = percent
            }
        }
        return percents
    }

    func watchedPercent(videoId: String) -> Int? {
        self.historySnapshot.videoEntries.first { $0.video.videoId == videoId }?.watchedPercent
    }

    /// Where to resume a video the Guest left partway, or nil to start over.
    /// Near either end counts as not started, the way YouTube resumes.
    func resumePosition(videoId: String) -> Double? {
        guard let entry = self.historySnapshot.videoEntries.first(where: { $0.video.videoId == videoId }),
              entry.position >= Self.resumeMargin
        else { return nil }
        if let duration = entry.duration, entry.position > duration - Self.resumeMargin {
            return nil
        }
        return entry.position
    }

    private static let resumeMargin: Double = 30

    /// Records that a video started playing. Watching it again moves it to the
    /// top instead of adding a second row, as YouTube's history does.
    func recordWatch(_ video: GuestVideo) {
        self.changeHistory { history, date in
            let previous = history.videoEntries.firstIndex { $0.video.videoId == video.videoId }
            var entry = GuestWatchEntry(
                id: UUID().uuidString.lowercased(),
                video: video,
                watchedAt: date,
                position: 0,
                duration: nil
            )
            if let previous {
                let old = history.videoEntries.remove(at: previous)
                entry.position = old.position
                entry.duration = old.duration
                if old.video.isPlaceholder == false, video.isPlaceholder {
                    entry.video = old.video
                }
            }
            history.videoEntries.insert(entry, at: 0)
            return true
        }
    }

    /// Remembers where the video is, for the progress bar and resuming. Kept
    /// in memory until `saveWatchPositions()` or quitting.
    func updateWatchPosition(videoId: String, position: Double, duration: Double?) {
        self.changeHistoryQuietly { history in
            guard let index = history.videoEntries.firstIndex(where: { $0.video.videoId == videoId }) else {
                return false
            }
            let rounded = position.rounded()
            let knownDuration = duration.flatMap { $0 > 0 ? $0 : nil } ?? history.videoEntries[index].duration
            guard history.videoEntries[index].position != rounded
                || history.videoEntries[index].duration != knownDuration
            else { return false }
            history.videoEntries[index].position = rounded
            history.videoEntries[index].duration = knownDuration
            return true
        }
    }

    /// Gives the latest watch of a video what the app learned about it after
    /// the watch began, such as a link's real title. Kept in memory with the
    /// positions.
    func updateWatchMetadata(_ video: GuestVideo) {
        guard !video.isPlaceholder else { return }
        self.changeHistoryQuietly { history in
            guard let index = history.videoEntries.firstIndex(where: { $0.video.videoId == video.videoId }),
                  history.videoEntries[index].video != video
            else { return false }
            history.videoEntries[index].video = video
            return true
        }
    }

    /// Writes the positions `updateWatchPosition` kept in memory.
    func saveWatchPositions() {
        self.saveHistory()
    }

    @discardableResult
    func removeWatchEntries(videoId: String) -> Bool {
        self.changeHistory { history, _ in
            let before = history.videoEntries.count
            history.videoEntries.removeAll { $0.video.videoId == videoId }
            return history.videoEntries.count != before
        }
    }

    func clearWatchHistory() {
        self.changeHistory { history, _ in
            guard !history.videoEntries.isEmpty else { return false }
            history.videoEntries.removeAll()
            return true
        }
    }

    // MARK: - Metadata repair

    /// Replaces placeholder rows once the real metadata for a video arrives.
    func fillInVideoMetadata(_ video: GuestVideo) {
        guard !video.isPlaceholder else { return }
        self.changeLibrary { snapshot, _ in
            var changed = false
            for index in snapshot.likedVideos.indices
                where snapshot.likedVideos[index].video.videoId == video.videoId
                && snapshot.likedVideos[index].video.isPlaceholder
            {
                snapshot.likedVideos[index].video = video
                changed = true
            }
            for index in snapshot.watchLater.indices
                where snapshot.watchLater[index].video.videoId == video.videoId
                && snapshot.watchLater[index].video.isPlaceholder
            {
                snapshot.watchLater[index].video = video
                changed = true
            }
            for playlistIndex in snapshot.videoPlaylists.indices {
                for entryIndex in snapshot.videoPlaylists[playlistIndex].entries.indices {
                    let entry = snapshot.videoPlaylists[playlistIndex].entries[entryIndex]
                    guard entry.video.videoId == video.videoId, entry.video.isPlaceholder else { continue }
                    snapshot.videoPlaylists[playlistIndex].entries[entryIndex].video = video
                    changed = true
                }
            }
            return changed
        }
        self.changeHistory { history, _ in
            var changed = false
            for index in history.videoEntries.indices
                where history.videoEntries[index].video.videoId == video.videoId
                && history.videoEntries[index].video.isPlaceholder
            {
                history.videoEntries[index].video = video
                changed = true
            }
            return changed
        }
    }

    // MARK: - Helpers

    private var youTubeSnapshot: GuestLibrarySnapshot {
        self.loadIfNeeded()
        return self.snapshot
    }
}
