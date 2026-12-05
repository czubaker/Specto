import Foundation
import Observation

// MARK: - GuestLibrary

/// The Guest's library on this Mac: likes, playlists, saved albums, playlists,
/// artists and podcasts, and listening history.
///
/// `YTMusicClient` answers account methods from here while the Guest is active
/// (ADR-0069), so the existing screens show local data with no changes.
@MainActor
@Observable
final class GuestLibrary {
    static let shared = GuestLibrary(store: .live)

    /// Oldest plays are dropped past this many entries.
    static let defaultHistoryLimit = 10000

    private(set) var snapshot = GuestLibrarySnapshot()
    private(set) var history = GuestHistorySnapshot()

    /// Bumped on every change so views and the client can tell content moved.
    private(set) var revision: UInt64 = 0

    @ObservationIgnored private let store: GuestLibraryStore
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var hasLoadedHistory = false
    /// Song metadata seen recently, so a mutation that only carries an ID can
    /// still store a title and artwork without a network request.
    @ObservationIgnored private var songHints: [String: Song] = [:]
    @ObservationIgnored private var songHintOrder: [String] = []
    @ObservationIgnored private var playlistHints: [String: Playlist] = [:]
    @ObservationIgnored private var albumHints: [String: Album] = [:]
    @ObservationIgnored private var artistHints: [String: Artist] = [:]
    @ObservationIgnored private var podcastHints: [String: PodcastShow] = [:]
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let historyLimit: Int
    /// Placeholder songs whose metadata is being fetched right now.
    @ObservationIgnored private var repairsInFlight: Set<String> = []
    /// YouTube videos, channels and playlists seen recently, for the same reason
    /// as `songHints` (see `GuestLibrary+YouTube.swift`).
    @ObservationIgnored var videoHints = GuestHintCache<GuestVideo>(limit: 2000)
    @ObservationIgnored var channelHints = GuestHintCache<YouTubeChannel>(limit: 500)
    @ObservationIgnored var videoPlaylistHints = GuestHintCache<YouTubePlaylist>(limit: 500)
    /// Placeholder videos whose metadata is being fetched right now.
    @ObservationIgnored var videoRepairsInFlight: Set<String> = []
    /// Placeholder videos whose metadata couldn't be found this session.
    @ObservationIgnored var videoRepairsFailed: Set<String> = []
    /// History changed in memory without a save scheduled (watch positions).
    @ObservationIgnored private var historyNeedsSave = false

    private static let songHintLimit = 2000

    init(
        store: GuestLibraryStore,
        now: @escaping () -> Date = Date.init,
        historyLimit: Int = GuestLibrary.defaultHistoryLimit
    ) {
        self.store = store
        self.now = now
        self.historyLimit = historyLimit
    }

    /// Loads the library from disk on first use. The app calls this at launch,
    /// so views reading like status never trigger the load mid-update.
    func loadIfNeeded() {
        guard !self.hasLoaded else { return }
        self.hasLoaded = true
        self.snapshot = self.store.loadLibrary() ?? GuestLibrarySnapshot()
        // An older file is upgraded when next saved, so a Specto that knows
        // only the old version leaves it alone from then on.
        self.snapshot.version = GuestLibrarySnapshot.currentVersion
        for liked in self.snapshot.likedSongs {
            self.rememberSong(liked.song)
        }
    }

    /// History can hold thousands of plays, so it loads when first needed
    /// rather than at launch.
    private func loadHistoryIfNeeded() {
        guard !self.hasLoadedHistory else { return }
        self.hasLoadedHistory = true
        self.history = self.store.loadHistory() ?? GuestHistorySnapshot()
        self.history.version = GuestLibrarySnapshot.currentVersion
    }

    /// Whether a damaged file is protecting itself from being overwritten.
    var isReadOnly: Bool {
        self.store.isLibraryReadOnly || self.store.isHistoryReadOnly
    }

    /// False while a damaged or newer `library.json` is protecting itself. A
    /// change then couldn't be saved, so the client refuses it instead of
    /// showing something that is gone at the next launch.
    var canChangeLibrary: Bool {
        self.loadIfNeeded()
        return !self.store.isLibraryReadOnly
    }

    /// The same for `history.json`.
    var canChangeHistory: Bool {
        self.loadHistoryIfNeeded()
        return !self.store.isHistoryReadOnly
    }

    // MARK: - Metadata hints

    /// Remembers what a song looks like, for mutations that only carry its ID.
    func rememberSong(_ song: Song) {
        guard !song.isGuestPlaceholder else { return }
        let videoId = song.videoId
        if self.songHints[videoId] == nil {
            self.songHintOrder.append(videoId)
            if self.songHintOrder.count > Self.songHintLimit {
                let dropped = self.songHintOrder.removeFirst()
                self.songHints.removeValue(forKey: dropped)
            }
        }
        self.songHints[videoId] = song.strippedForGuestLibrary
    }

    func rememberSongs(_ songs: some Sequence<Song>) {
        for song in songs {
            self.rememberSong(song)
        }
    }

    func rememberPlaylist(_ playlist: Playlist) {
        self.playlistHints[playlist.id] = playlist
    }

    func rememberAlbum(_ album: Album, targetPlaylistId: String?) {
        let stored = Album(
            id: album.id,
            title: album.title,
            artists: album.artists,
            thumbnailURL: album.thumbnailURL,
            year: album.year,
            trackCount: album.trackCount,
            libraryTargetId: targetPlaylistId ?? album.libraryTargetId
        )
        self.albumHints[album.id] = stored
        if let target = stored.libraryTargetId {
            self.albumHints[target] = stored
        }
    }

    func rememberArtist(_ artist: Artist, channelId: String) {
        self.artistHints[channelId] = artist
    }

    func rememberPodcast(_ show: PodcastShow) {
        self.podcastHints[show.id] = show
    }

    func songHint(videoId: String) -> Song? {
        self.songHints[videoId]
    }

    func playlistHint(id: String) -> Playlist? {
        self.playlistHints[id]
    }

    func albumHint(playlistId: String) -> Album? {
        self.albumHints[playlistId]
    }

    func artistHint(channelId: String) -> Artist? {
        self.artistHints[channelId]
    }

    func podcastHint(showId: String) -> PodcastShow? {
        self.podcastHints[showId]
    }

    // MARK: - Ratings

    func likeStatus(videoId: String) -> LikeStatus {
        self.loadIfNeeded()
        if self.snapshot.likedSongs.contains(where: { $0.song.videoId == videoId }) {
            return .like
        }
        if self.snapshot.dislikedVideoIds.contains(videoId) {
            return .dislike
        }
        return .indifferent
    }

    /// The songs the Guest disliked, which its radio leaves out (ADR-0071).
    var dislikedVideoIds: Set<String> {
        self.loadIfNeeded()
        return Set(self.snapshot.dislikedVideoIds)
    }

    var likedSongs: [Song] {
        self.loadIfNeeded()
        return self.snapshot.likedSongs.map { liked in
            var song = liked.song
            song.likeStatus = .like
            return song
        }
    }

    func setRating(_ rating: LikeStatus, song: Song) {
        self.loadIfNeeded()
        let videoId = song.videoId
        self.snapshot.likedSongs.removeAll { $0.song.videoId == videoId }
        self.snapshot.dislikedVideoIds.removeAll { $0 == videoId }
        switch rating {
        case .like:
            self.snapshot.likedSongs.insert(
                GuestLikedSong(song: song.strippedForGuestLibrary, likedAt: self.now()),
                at: 0
            )
        case .dislike:
            self.snapshot.dislikedVideoIds.insert(videoId, at: 0)
        case .indifferent:
            break
        }
        self.didChangeLibrary()
    }

    // MARK: - Own playlists

    var playlists: [GuestPlaylist] {
        self.loadIfNeeded()
        return self.snapshot.playlists
    }

    func playlist(id: String) -> GuestPlaylist? {
        self.loadIfNeeded()
        let id = GuestPlaylistID.normalized(id)
        return self.snapshot.playlists.first { $0.id == id }
    }

    @discardableResult
    func createPlaylist(title: String, description: String?, songs: [Song]) -> String {
        self.loadIfNeeded()
        let date = self.now()
        let playlist = GuestPlaylist(
            id: GuestPlaylistID.make(),
            title: title,
            description: description?.isEmpty == true ? nil : description,
            createdAt: date,
            updatedAt: date,
            entries: songs.map { self.makeEntry($0, at: date) }
        )
        self.snapshot.playlists.insert(playlist, at: 0)
        self.didChangeLibrary()
        return playlist.id
    }

    /// Returns false when the playlist doesn't exist.
    @discardableResult
    func deletePlaylist(id: String) -> Bool {
        self.loadIfNeeded()
        let id = GuestPlaylistID.normalized(id)
        let countBefore = self.snapshot.playlists.count
        self.snapshot.playlists.removeAll { $0.id == id }
        guard self.snapshot.playlists.count != countBefore else { return false }
        self.didChangeLibrary()
        return true
    }

    @discardableResult
    func addSong(_ song: Song, toPlaylist id: String) -> Bool {
        self.updatePlaylist(id: id) { playlist, date in
            playlist.entries.append(self.makeEntry(song, at: date))
        }
    }

    /// Removes the occurrence `entryId` names, or the first occurrence of the song.
    @discardableResult
    func removeSong(videoId: String, entryId: String?, fromPlaylist id: String) -> Bool {
        var removed = false
        let updated = self.updatePlaylist(id: id) { playlist, _ in
            if let entryId, let index = playlist.entries.firstIndex(where: { $0.id == entryId }) {
                playlist.entries.remove(at: index)
                removed = true
            } else if let index = playlist.entries.firstIndex(where: { $0.song.videoId == videoId }) {
                playlist.entries.remove(at: index)
                removed = true
            }
        }
        return updated && removed
    }

    @discardableResult
    func renamePlaylist(id: String, title: String, description: String?) -> Bool {
        self.updatePlaylist(id: id) { playlist, _ in
            playlist.title = title
            playlist.description = description?.isEmpty == true ? nil : description
        }
    }

    private func updatePlaylist(id: String, _ change: (inout GuestPlaylist, Date) -> Void) -> Bool {
        self.loadIfNeeded()
        let id = GuestPlaylistID.normalized(id)
        guard let index = self.snapshot.playlists.firstIndex(where: { $0.id == id }) else { return false }
        let date = self.now()
        change(&self.snapshot.playlists[index], date)
        self.snapshot.playlists[index].updatedAt = date
        self.didChangeLibrary()
        return true
    }

    private func makeEntry(_ song: Song, at date: Date) -> GuestPlaylist.Entry {
        GuestPlaylist.Entry(id: UUID().uuidString.lowercased(), song: song.strippedForGuestLibrary, addedAt: date)
    }

    // MARK: - Saved playlists and albums

    var savedPlaylists: [Playlist] {
        self.loadIfNeeded()
        return self.snapshot.savedPlaylists
    }

    var savedAlbums: [Album] {
        self.loadIfNeeded()
        return self.snapshot.savedAlbums
    }

    func isSaved(playlistId: String) -> Bool {
        self.loadIfNeeded()
        let key = LibraryContentIdentity.playlistKey(for: playlistId)
        return self.snapshot.savedPlaylists.contains { LibraryContentIdentity.playlistKey(for: $0.id) == key }
            || self.snapshot.savedAlbums.contains { $0.id == playlistId || $0.libraryTargetId == playlistId }
    }

    func savePlaylist(_ playlist: Playlist) {
        self.loadIfNeeded()
        let key = LibraryContentIdentity.playlistKey(for: playlist.id)
        self.snapshot.savedPlaylists.removeAll { LibraryContentIdentity.playlistKey(for: $0.id) == key }
        self.snapshot.savedPlaylists.insert(playlist, at: 0)
        self.didChangeLibrary()
    }

    func saveAlbum(_ album: Album) {
        self.loadIfNeeded()
        self.snapshot.savedAlbums.removeAll { $0.id == album.id || Self.sharesTarget($0, album) }
        self.snapshot.savedAlbums.insert(album, at: 0)
        self.didChangeLibrary()
    }

    /// Removes a saved playlist or album by the ID it was saved under.
    @discardableResult
    func removeSaved(playlistId: String) -> Bool {
        self.loadIfNeeded()
        let key = LibraryContentIdentity.playlistKey(for: playlistId)
        let before = self.snapshot.savedPlaylists.count + self.snapshot.savedAlbums.count
        self.snapshot.savedPlaylists.removeAll { LibraryContentIdentity.playlistKey(for: $0.id) == key }
        self.snapshot.savedAlbums.removeAll { $0.id == playlistId || $0.libraryTargetId == playlistId }
        guard self.snapshot.savedPlaylists.count + self.snapshot.savedAlbums.count != before else { return false }
        self.didChangeLibrary()
        return true
    }

    private static func sharesTarget(_ lhs: Album, _ rhs: Album) -> Bool {
        guard let target = lhs.libraryTargetId else { return false }
        return target == rhs.libraryTargetId
    }

    // MARK: - Artists and podcasts

    var artists: [Artist] {
        self.loadIfNeeded()
        return self.snapshot.artists
    }

    var podcastShows: [PodcastShow] {
        self.loadIfNeeded()
        return self.snapshot.podcastShows
    }

    func isSubscribed(artistChannelId channelId: String) -> Bool {
        self.loadIfNeeded()
        return self.snapshot.artists.contains { $0.id == channelId }
    }

    func subscribe(artist: Artist, channelId: String) {
        self.loadIfNeeded()
        self.snapshot.artists.removeAll { $0.id == channelId }
        let stored = Artist(
            id: channelId,
            name: artist.name,
            thumbnailURL: artist.thumbnailURL,
            subtitle: artist.subtitle,
            profileKind: artist.profileKind
        )
        self.snapshot.artists.insert(stored, at: 0)
        self.didChangeLibrary()
    }

    @discardableResult
    func unsubscribe(artistChannelId channelId: String) -> Bool {
        self.loadIfNeeded()
        let before = self.snapshot.artists.count
        self.snapshot.artists.removeAll { $0.id == channelId }
        guard self.snapshot.artists.count != before else { return false }
        self.didChangeLibrary()
        return true
    }

    func isSubscribed(podcastId showId: String) -> Bool {
        self.loadIfNeeded()
        return self.snapshot.podcastShows.contains { $0.id == showId }
    }

    func subscribe(podcast show: PodcastShow) {
        self.loadIfNeeded()
        self.snapshot.podcastShows.removeAll { $0.id == show.id }
        self.snapshot.podcastShows.insert(show, at: 0)
        self.didChangeLibrary()
    }

    @discardableResult
    func unsubscribe(podcastId showId: String) -> Bool {
        self.loadIfNeeded()
        let before = self.snapshot.podcastShows.count
        self.snapshot.podcastShows.removeAll { $0.id == showId }
        guard self.snapshot.podcastShows.count != before else { return false }
        self.didChangeLibrary()
        return true
    }

    // MARK: - History

    var historyEntries: [GuestHistoryEntry] {
        self.loadHistoryIfNeeded()
        return self.history.entries
    }

    /// Records a play. A replay of the song that just played moves it to the top
    /// instead of adding a second row, the way YouTube Music's history behaves.
    func recordPlay(_ song: Song) {
        self.rememberSong(song)
        guard self.canChangeHistory else { return }
        let stored = song.strippedForGuestLibrary
        let entry = GuestHistoryEntry(id: UUID().uuidString.lowercased(), song: stored, playedAt: self.now())
        if self.history.entries.first?.song.videoId == song.videoId {
            self.history.entries[0] = entry
        } else {
            self.history.entries.insert(entry, at: 0)
        }
        if self.history.entries.count > self.historyLimit {
            self.history.entries.removeLast(self.history.entries.count - self.historyLimit)
        }
        self.revision &+= 1
        self.store.scheduleHistorySave(self.history)
    }

    func removeHistoryEntries(videoId: String) {
        guard self.canChangeHistory else { return }
        let before = self.history.entries.count
        self.history.entries.removeAll { $0.song.videoId == videoId }
        guard self.history.entries.count != before else { return }
        self.revision &+= 1
        self.store.scheduleHistorySave(self.history)
    }

    func clearHistory() {
        guard self.canChangeHistory, !self.history.entries.isEmpty else { return }
        self.history.entries.removeAll()
        self.revision &+= 1
        self.store.scheduleHistorySave(self.history)
    }

    // MARK: - Metadata repair

    /// Claims the placeholders not already being repaired, up to `limit`.
    func beginRepairs(_ songs: some Sequence<Song>, limit: Int) -> [String] {
        var claimed: [String] = []
        for song in songs where song.isGuestPlaceholder && claimed.count < limit {
            guard self.repairsInFlight.insert(song.videoId).inserted else { continue }
            claimed.append(song.videoId)
        }
        return claimed
    }

    func endRepair(videoId: String) {
        self.repairsInFlight.remove(videoId)
    }

    /// Replaces placeholder rows once the real metadata for a song arrives.
    func fillInMetadata(_ song: Song) {
        self.rememberSong(song)
        guard self.canChangeLibrary else { return }
        let stored = song.strippedForGuestLibrary
        var changed = false
        for index in self.snapshot.likedSongs.indices
            where self.snapshot.likedSongs[index].song.videoId == song.videoId
            && self.snapshot.likedSongs[index].song.isGuestPlaceholder
        {
            self.snapshot.likedSongs[index].song = stored
            changed = true
        }
        for playlistIndex in self.snapshot.playlists.indices {
            for entryIndex in self.snapshot.playlists[playlistIndex].entries.indices {
                let entry = self.snapshot.playlists[playlistIndex].entries[entryIndex]
                guard entry.song.videoId == song.videoId, entry.song.isGuestPlaceholder else { continue }
                self.snapshot.playlists[playlistIndex].entries[entryIndex].song = stored
                changed = true
            }
        }
        if changed {
            self.didChangeLibrary()
        }
    }

    // MARK: - Import

    /// Adds an imported library and history to the Guest's and returns what
    /// was added (ADR-0072). Nothing the Guest has is replaced or removed.
    /// Nil, with nothing changed, while a file is protecting itself and the
    /// import would touch it.
    func merge(library incoming: GuestLibrarySnapshot, history incomingHistory: GuestHistorySnapshot) -> GuestLibraryCounts? {
        let touchesHistory = !incomingHistory.entries.isEmpty || !incomingHistory.videoEntries.isEmpty
        guard self.canChangeLibrary, !touchesHistory || self.canChangeHistory else { return nil }
        let before = self.snapshot
        var added = GuestLibraryMerge.merge(incoming, into: &self.snapshot)
        if self.snapshot != before {
            for liked in incoming.likedSongs where !liked.song.isGuestPlaceholder {
                self.rememberSong(liked.song)
            }
            self.didChangeLibrary()
        }
        if touchesHistory {
            added.history = GuestLibraryMerge.merge(incomingHistory, into: &self.history, limit: self.historyLimit)
            if added.history > 0 {
                self.historyNeedsSave = false
                self.revision &+= 1
                self.store.scheduleHistorySave(self.history)
            }
        }
        return added
    }

    // MARK: - Testing

    /// Replaces everything, for tests.
    func replace(library: GuestLibrarySnapshot, history: GuestHistorySnapshot) {
        self.hasLoaded = true
        self.hasLoadedHistory = true
        self.snapshot = library
        self.history = history
        self.revision &+= 1
        self.store.scheduleLibrarySave(library)
        self.store.scheduleHistorySave(history)
    }

    /// Writes pending changes now. Called when the app quits.
    func flush() {
        self.saveHistory()
        self.store.flush()
    }

    private func didChangeLibrary() {
        self.revision &+= 1
        self.store.scheduleLibrarySave(self.snapshot)
    }

    // MARK: - Extensions

    /// Applies a change from an extension in another file, such as YouTube's
    /// collections. Saves only when `change` reports that something changed.
    /// Refused while `library.json` is protecting itself, so nothing lives
    /// only in memory.
    @discardableResult
    func changeLibrary(_ change: (inout GuestLibrarySnapshot, Date) -> Bool) -> Bool {
        guard self.canChangeLibrary, change(&self.snapshot, self.now()) else { return false }
        self.didChangeLibrary()
        return true
    }

    /// The same for history. Refused while `history.json` is protecting itself.
    @discardableResult
    func changeHistory(_ change: (inout GuestHistorySnapshot, Date) -> Bool) -> Bool {
        guard self.canChangeHistory, change(&self.history, self.now()) else { return false }
        self.trimHistory()
        self.historyNeedsSave = false
        self.revision &+= 1
        self.store.scheduleHistorySave(self.history)
        return true
    }

    /// Changes history in memory only, for updates too frequent to write each
    /// time (where a video is). `saveHistory()`, the next change, or quitting
    /// writes it.
    func changeHistoryQuietly(_ change: (inout GuestHistorySnapshot) -> Bool) {
        guard self.canChangeHistory, change(&self.history) else { return }
        self.historyNeedsSave = true
    }

    /// Writes quiet history changes.
    func saveHistory() {
        guard self.historyNeedsSave else { return }
        self.historyNeedsSave = false
        self.revision &+= 1
        self.store.scheduleHistorySave(self.history)
    }

    /// Drops the oldest plays and watches past the limit.
    private func trimHistory() {
        if self.history.entries.count > self.historyLimit {
            self.history.entries.removeLast(self.history.entries.count - self.historyLimit)
        }
        if self.history.videoEntries.count > self.historyLimit {
            self.history.videoEntries.removeLast(self.history.videoEntries.count - self.historyLimit)
        }
    }

    /// Loaded history, for extensions in other files.
    var historySnapshot: GuestHistorySnapshot {
        self.loadHistoryIfNeeded()
        return self.history
    }
}
