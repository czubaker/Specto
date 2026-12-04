import Foundation
import Testing
@testable import Specto

@Suite(.tags(.service))
@MainActor
struct GuestLibraryTests {
    private func makeLibrary(historyLimit: Int = GuestLibrary.defaultHistoryLimit) -> GuestLibrary {
        GuestLibrary(store: GuestLibraryStore(directory: nil), historyLimit: historyLimit)
    }

    private func song(_ id: String, title: String? = nil) -> Song {
        Song(
            id: id,
            title: title ?? "Song \(id)",
            artists: [Artist(id: "artist-\(id)", name: "Artist \(id)")],
            thumbnailURL: URL(string: "https://example.com/\(id).jpg"),
            videoId: id,
            likeStatus: .like,
            isInLibrary: true,
            feedbackTokens: FeedbackTokens(add: "mock-add", remove: "mock-remove"),
            playlistSetVideoId: "mock-set"
        )
    }

    // MARK: - Ratings

    @Test("Likes are newest first and stored without account-only fields")
    func likesAreNewestFirstAndStripped() {
        let library = self.makeLibrary()
        library.setRating(.like, song: self.song("a"))
        library.setRating(.like, song: self.song("b"))

        #expect(library.likedSongs.map(\.videoId) == ["b", "a"])
        let stored = library.snapshot.likedSongs[0].song
        #expect(stored.feedbackTokens == nil)
        #expect(stored.isInLibrary == nil)
        #expect(stored.playlistSetVideoId == nil)
        #expect(library.likedSongs[0].likeStatus == .like)
    }

    @Test("A dislike replaces a like, and indifferent clears both")
    func dislikeReplacesLike() {
        let library = self.makeLibrary()
        let song = self.song("a")
        library.setRating(.like, song: song)
        library.setRating(.dislike, song: song)

        #expect(library.likeStatus(videoId: "a") == .dislike)
        #expect(library.likedSongs.isEmpty)

        library.setRating(.indifferent, song: song)
        #expect(library.likeStatus(videoId: "a") == .indifferent)
        #expect(library.snapshot.dislikedVideoIds.isEmpty)
    }

    // MARK: - Playlists

    @Test("Own playlists keep duplicates and remove the named occurrence")
    func playlistsRemoveTheNamedOccurrence() throws {
        let library = self.makeLibrary()
        let id = library.createPlaylist(title: "Road", description: "", songs: [self.song("a")])
        #expect(GuestPlaylistID.isLocal(id))
        #expect(library.playlist(id: id)?.description == nil)

        library.addSong(self.song("b"), toPlaylist: id)
        library.addSong(self.song("a"), toPlaylist: id)
        let entries = try #require(library.playlist(id: id)?.entries)
        #expect(entries.map(\.song.videoId) == ["a", "b", "a"])

        #expect(library.removeSong(videoId: "a", entryId: entries[2].id, fromPlaylist: id))
        #expect(library.playlist(id: id)?.entries.map(\.id) == [entries[0].id, entries[1].id])

        #expect(library.removeSong(videoId: "b", entryId: nil, fromPlaylist: id))
        #expect(library.playlist(id: id)?.entries.map(\.song.videoId) == ["a"])
        #expect(!library.removeSong(videoId: "missing", entryId: nil, fromPlaylist: id))
    }

    @Test("Playlist IDs survive the VL browse prefix")
    func playlistIDsSurviveBrowsePrefix() {
        let library = self.makeLibrary()
        let id = library.createPlaylist(title: "Road", description: nil, songs: [])

        #expect(library.playlist(id: "VL" + id)?.id == id)
        #expect(GuestPlaylistID.isLocal("VL" + id))
        #expect(!GuestPlaylistID.isLocal("PLmock"))
        #expect(library.deletePlaylist(id: id))
        #expect(!library.deletePlaylist(id: id))
    }

    @Test("A local playlist has no share link")
    func localPlaylistHasNoShareLink() {
        let local = Playlist(id: GuestPlaylistID.make(), title: "Road", description: nil, thumbnailURL: nil, trackCount: 0)
        let remote = Playlist(id: "PLmock", title: "Mix", description: nil, thumbnailURL: nil, trackCount: 0)

        #expect(local.shareURL == nil)
        #expect(remote.shareURL != nil)
    }

    @Test("Renaming changes the title and clears an empty description")
    func renamePlaylist() {
        let library = self.makeLibrary()
        let id = library.createPlaylist(title: "Old", description: "Notes", songs: [])

        #expect(library.renamePlaylist(id: id, title: "New", description: ""))
        #expect(library.playlist(id: id)?.title == "New")
        #expect(library.playlist(id: id)?.description == nil)
    }

    // MARK: - Saved items

    @Test("Saved albums match by browse ID or by the playlist they were saved under")
    func savedAlbumsMatchEitherID() {
        let library = self.makeLibrary()
        let album = Album(
            id: "MPREmock",
            title: "Album",
            artists: nil,
            thumbnailURL: nil,
            year: nil,
            trackCount: 10,
            libraryTargetId: "OLAKmock"
        )
        library.saveAlbum(album)

        #expect(library.isSaved(playlistId: "OLAKmock"))
        #expect(library.isSaved(playlistId: "MPREmock"))
        #expect(library.removeSaved(playlistId: "OLAKmock"))
        #expect(library.savedAlbums.isEmpty)
    }

    @Test("Saving a playlist twice keeps one copy at the top")
    func savingPlaylistTwiceKeepsOne() {
        let library = self.makeLibrary()
        let first = Playlist(id: "PLone", title: "One", description: nil, thumbnailURL: nil, trackCount: 1)
        let second = Playlist(id: "PLtwo", title: "Two", description: nil, thumbnailURL: nil, trackCount: 2)
        library.savePlaylist(first)
        library.savePlaylist(second)
        library.savePlaylist(first)

        #expect(library.savedPlaylists.map(\.id) == ["PLone", "PLtwo"])
        #expect(library.isSaved(playlistId: "VLPLtwo"))
    }

    @Test("Artists and podcasts subscribe and unsubscribe by ID")
    func artistsAndPodcasts() {
        let library = self.makeLibrary()
        library.subscribe(artist: Artist(id: "browse-id", name: "Artist"), channelId: "UCmock")
        #expect(library.isSubscribed(artistChannelId: "UCmock"))
        #expect(library.artists.first?.id == "UCmock")
        #expect(library.unsubscribe(artistChannelId: "UCmock"))
        #expect(!library.unsubscribe(artistChannelId: "UCmock"))

        let show = PodcastShow(
            id: "MPSPPmock",
            title: "Show",
            author: nil,
            description: nil,
            thumbnailURL: nil,
            episodeCount: nil
        )
        library.subscribe(podcast: show)
        #expect(library.isSubscribed(podcastId: "MPSPPmock"))
        #expect(library.unsubscribe(podcastId: "MPSPPmock"))
    }

    // MARK: - History

    @Test("Replaying the latest song moves it instead of adding a row")
    func replayMovesLatest() {
        var date = Date(timeIntervalSince1970: 1000)
        let library = GuestLibrary(store: GuestLibraryStore(directory: nil), now: { date })
        library.recordPlay(self.song("a"))
        date += 60
        library.recordPlay(self.song("a"))

        #expect(library.historyEntries.count == 1)
        #expect(library.historyEntries[0].playedAt == date)

        library.recordPlay(self.song("b"))
        library.recordPlay(self.song("a"))
        #expect(library.historyEntries.map(\.song.videoId) == ["a", "b", "a"])
    }

    @Test("History keeps the newest plays up to the limit")
    func historyLimit() {
        let library = self.makeLibrary(historyLimit: 3)
        for id in ["a", "b", "c", "d"] {
            library.recordPlay(self.song(id))
        }

        #expect(library.historyEntries.map(\.song.videoId) == ["d", "c", "b"])
        library.removeHistoryEntries(videoId: "c")
        #expect(library.historyEntries.map(\.song.videoId) == ["d", "b"])
        library.clearHistory()
        #expect(library.historyEntries.isEmpty)
    }

    // MARK: - Metadata

    @Test("Placeholders are replaced once metadata arrives")
    func placeholdersAreFilledIn() {
        let library = self.makeLibrary()
        library.setRating(.like, song: .guestPlaceholder(videoId: "a"))
        let id = library.createPlaylist(title: "Road", description: nil, songs: [.guestPlaceholder(videoId: "a")])

        library.fillInMetadata(self.song("a", title: "Real Title"))

        #expect(library.likedSongs.first?.title == "Real Title")
        #expect(library.playlist(id: id)?.entries.first?.song.title == "Real Title")
        #expect(library.songHint(videoId: "a")?.title == "Real Title")
    }

    @Test("Placeholders are never remembered as hints")
    func placeholdersAreNotHints() {
        let library = self.makeLibrary()
        library.rememberSong(.guestPlaceholder(videoId: "a"))
        #expect(library.songHint(videoId: "a") == nil)
    }

    // MARK: - Persistence

    @Test("The library and history survive a relaunch")
    func persistenceRoundTrip() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = GuestLibrary(store: GuestLibraryStore(directory: directory, saveDelay: .seconds(60)))
        library.loadIfNeeded()
        library.setRating(.like, song: self.song("a"))
        let playlistId = library.createPlaylist(title: "Road", description: nil, songs: [self.song("b")])
        library.recordPlay(self.song("c"))
        library.flush()

        let reopened = GuestLibrary(store: GuestLibraryStore(directory: directory))
        reopened.loadIfNeeded()
        #expect(reopened.likedSongs.map(\.videoId) == ["a"])
        #expect(reopened.playlist(id: playlistId)?.entries.map(\.song.videoId) == ["b"])
        #expect(reopened.historyEntries.map(\.song.videoId) == ["c"])
        #expect(!reopened.isReadOnly)
    }

    /// Background writes that only run when a test says so.
    private final class HeldWrites: @unchecked Sendable {
        private let lock = NSLock()
        private var work: [@Sendable () -> Void] = []

        var count: Int {
            self.lock.withLock { self.work.count }
        }

        func hold(_ work: @escaping @Sendable () -> Void) {
            self.lock.withLock { self.work.append(work) }
        }

        func runAll() {
            let held = self.lock.withLock {
                defer { self.work.removeAll() }
                return self.work
            }
            held.forEach { $0() }
        }
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0 ..< 200 {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test("Quitting during a background write still saves it, and the late copy is dropped")
    func flushCoversUnfinishedBackgroundWrite() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let held = HeldWrites()
        let writer = GuestLibraryFileWriter(runInBackground: { held.hold($0) })
        let library = GuestLibrary(store: GuestLibraryStore(directory: directory, saveDelay: .zero, writer: writer))
        library.loadIfNeeded()

        library.setRating(.like, song: self.song("a"))
        #expect(await self.waitUntil { held.count == 1 })
        library.flush()

        let afterQuit = GuestLibrary(store: GuestLibraryStore(directory: directory))
        afterQuit.loadIfNeeded()
        #expect(afterQuit.likedSongs.map(\.videoId) == ["a"])

        library.setRating(.like, song: self.song("b"))
        #expect(await self.waitUntil { held.count == 2 })
        library.setRating(.indifferent, song: self.song("b"))
        library.flush()
        held.runAll()

        let reopened = GuestLibrary(store: GuestLibraryStore(directory: directory))
        reopened.loadIfNeeded()
        #expect(reopened.likedSongs.map(\.videoId) == ["a"])
    }

    @Test("A damaged file is left alone instead of being replaced by an empty one")
    func damagedFileIsNotOverwritten() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = Data("not json".utf8)
        let libraryURL = directory.appendingPathComponent("library.json")
        try damaged.write(to: libraryURL)

        let library = GuestLibrary(store: GuestLibraryStore(directory: directory))
        library.loadIfNeeded()
        #expect(library.isReadOnly)
        library.setRating(.like, song: self.song("a"))
        library.flush()

        #expect(try Data(contentsOf: libraryURL) == damaged)
    }

    @Test("A file with a version this Specto doesn't know is left alone")
    func unknownOlderVersionIsNotOverwritten() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var unknown = GuestLibrarySnapshot()
        unknown.version = 0
        let data = try JSONEncoder.guestLibrary.encode(unknown)
        let libraryURL = directory.appendingPathComponent("library.json")
        try data.write(to: libraryURL)

        let library = GuestLibrary(store: GuestLibraryStore(directory: directory))
        #expect(!library.canChangeLibrary)
        library.flush()

        #expect(try Data(contentsOf: libraryURL) == data)
    }

    @Test("Plays aren't recorded while history.json is protecting itself")
    func damagedHistoryRecordsNothing() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = Data("not json".utf8)
        let historyURL = directory.appendingPathComponent("history.json")
        try damaged.write(to: historyURL)

        let library = GuestLibrary(store: GuestLibraryStore(directory: directory))
        library.recordPlay(self.song("a"))
        library.flush()

        #expect(library.historyEntries.isEmpty)
        #expect(try Data(contentsOf: historyURL) == damaged)
    }

    @Test("A file from a newer Specto is left alone")
    func newerFileIsNotOverwritten() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var future = GuestLibrarySnapshot()
        future.version = GuestLibrarySnapshot.currentVersion + 1
        let data = try JSONEncoder.guestLibrary.encode(future)
        let libraryURL = directory.appendingPathComponent("library.json")
        try data.write(to: libraryURL)

        let library = GuestLibrary(store: GuestLibraryStore(directory: directory))
        library.loadIfNeeded()
        #expect(library.isReadOnly)
        library.setRating(.like, song: self.song("a"))
        library.flush()

        #expect(try Data(contentsOf: libraryURL) == data)
    }
}
