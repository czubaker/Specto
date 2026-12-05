import Foundation
import Testing
@testable import Specto

/// Merging libraries into the Guest's and its library file (ADR-0072).
@Suite(.tags(.service))
@MainActor
struct GuestLibraryTransferTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    private func song(_ id: String) -> Song {
        Song(id: id, title: "Song \(id)", artists: [Artist(id: "artist-\(id)", name: "Artist \(id)")], videoId: id)
    }

    private func video(_ id: String) -> GuestVideo {
        GuestVideo(YouTubeVideo(videoId: id, title: "Video \(id)", channelName: "Channel"))
    }

    private func liked(_ id: String, minutesAgo: Double) -> GuestLikedSong {
        GuestLikedSong(song: self.song(id), likedAt: self.day.addingTimeInterval(-minutesAgo * 60))
    }

    private func playlist(_ id: String, songs: [String]) -> GuestPlaylist {
        GuestPlaylist(
            id: GuestPlaylistID.prefix + id,
            title: "Playlist \(id)",
            description: nil,
            createdAt: self.day,
            updatedAt: self.day,
            entries: songs.map { GuestPlaylist.Entry(id: "entry-\($0)", song: self.song($0), addedAt: self.day) }
        )
    }

    private func channel(_ id: String) -> GuestChannel {
        GuestChannel(YouTubeChannel(channelId: id, name: "Channel \(id)"), subscribedAt: self.day)
    }

    // MARK: - Merge

    @Test("A merge adds what's missing, keeps what's there, and orders likes by date")
    func mergeAddsMissingItems() {
        var library = GuestLibrarySnapshot()
        library.likedSongs = [self.liked("a", minutesAgo: 10)]
        library.channels = [self.channel("UC-one")]
        var incoming = GuestLibrarySnapshot()
        incoming.likedSongs = [self.liked("b", minutesAgo: 5), self.liked("a", minutesAgo: 1), self.liked("c", minutesAgo: 20)]
        incoming.channels = [self.channel("UC-one"), self.channel("UC-two")]
        incoming.savedPlaylists = [Playlist(id: "VLPL-saved", title: "Saved", description: nil, thumbnailURL: nil, trackCount: nil)]

        let added = GuestLibraryMerge.merge(incoming, into: &library)

        #expect(added == GuestLibraryCounts(likedSongs: 2, playlists: 1, channels: 1))
        #expect(library.likedSongs.map(\.song.videoId) == ["b", "a", "c"])
        // The Guest's own like keeps its date.
        #expect(library.likedSongs[1].likedAt == self.day.addingTimeInterval(-600))
        #expect(library.channels.map(\.channelId).sorted() == ["UC-one", "UC-two"])
    }

    @Test("Merging the same library twice adds nothing the second time")
    func mergeIsIdempotent() {
        var incoming = GuestLibrarySnapshot()
        incoming.likedSongs = [self.liked("a", minutesAgo: 1)]
        incoming.playlists = [self.playlist("road", songs: ["a", "b"])]
        incoming.watchLater = [GuestVideoEntry(video: self.video("v1"), addedAt: self.day)]
        incoming.artists = [Artist(id: "UCartist", name: "Artist")]
        var library = GuestLibrarySnapshot()

        let first = GuestLibraryMerge.merge(incoming, into: &library)
        let afterFirst = library
        let second = GuestLibraryMerge.merge(incoming, into: &library)

        #expect(first.total == 4)
        #expect(second.isEmpty)
        #expect(library == afterFirst)
    }

    @Test("A rating the Guest made wins over an imported one")
    func guestRatingsWin() {
        var library = GuestLibrarySnapshot()
        library.dislikedVideoIds = ["a"]
        library.likedSongs = [self.liked("b", minutesAgo: 1)]
        library.dislikedYouTubeVideoIds = ["v1"]
        var incoming = GuestLibrarySnapshot()
        incoming.likedSongs = [self.liked("a", minutesAgo: 1)]
        incoming.dislikedVideoIds = ["b", "c"]
        incoming.likedVideos = [GuestVideoEntry(video: self.video("v1"), addedAt: self.day)]

        let added = GuestLibraryMerge.merge(incoming, into: &library)

        #expect(added.likedSongs == 0)
        #expect(added.likedVideos == 0)
        #expect(library.likedSongs.map(\.song.videoId) == ["b"])
        #expect(library.dislikedVideoIds == ["a", "c"])
        #expect(library.likedVideos.isEmpty)
    }

    @Test("An own playlist with the same ID gets the songs it lacks, once each")
    func playlistsMergeByID() {
        var library = GuestLibrarySnapshot()
        library.playlists = [self.playlist("road", songs: ["a", "b"])]
        var incoming = GuestLibrarySnapshot()
        incoming.playlists = [self.playlist("road", songs: ["b", "c", "c"]), self.playlist("gym", songs: ["d"])]

        let added = GuestLibraryMerge.merge(incoming, into: &library)

        #expect(added.playlists == 1)
        #expect(library.playlists.map(\.id) == [GuestPlaylistID.prefix + "road", GuestPlaylistID.prefix + "gym"])
        #expect(library.playlists[0].entries.map(\.song.videoId) == ["a", "b", "c"])
    }

    @Test("A playlist without a local ID isn't merged as an own playlist")
    func nonLocalPlaylistsAreSkipped() {
        var incoming = GuestLibrarySnapshot()
        var foreign = self.playlist("x", songs: ["a"])
        foreign = GuestPlaylist(id: "PLnotlocal", title: foreign.title, description: nil, createdAt: self.day, updatedAt: self.day, entries: foreign.entries)
        incoming.playlists = [foreign]
        var library = GuestLibrarySnapshot()

        #expect(GuestLibraryMerge.merge(incoming, into: &library).isEmpty)
        #expect(library.playlists.isEmpty)
    }

    @Test("Albums merge by ID or by library target")
    func albumsMergeByTarget() {
        var library = GuestLibrarySnapshot()
        library.savedAlbums = [Album(id: "MPREb_one", title: "One", artists: nil, thumbnailURL: nil, year: nil, trackCount: nil, libraryTargetId: "OLAK5uy_one")]
        var incoming = GuestLibrarySnapshot()
        incoming.savedAlbums = [
            Album(id: "MPREb_other", title: "One again", artists: nil, thumbnailURL: nil, year: nil, trackCount: nil, libraryTargetId: "OLAK5uy_one"),
            Album(id: "MPREb_two", title: "Two", artists: nil, thumbnailURL: nil, year: nil, trackCount: nil, libraryTargetId: "OLAK5uy_two"),
        ]

        #expect(GuestLibraryMerge.merge(incoming, into: &library).albums == 1)
        #expect(library.savedAlbums.map(\.id) == ["MPREb_one", "MPREb_two"])
    }

    @Test("History merges newest first, drops duplicates, and keeps the newest up to the limit")
    func historyMergesWithLimit() {
        func play(_ id: String, _ minutesAgo: Double) -> GuestHistoryEntry {
            GuestHistoryEntry(id: "play-\(id)-\(minutesAgo)", song: self.song(id), playedAt: self.day.addingTimeInterval(-minutesAgo * 60))
        }
        var history = GuestHistorySnapshot()
        history.entries = [play("a", 1), play("b", 10)]
        var incoming = GuestHistorySnapshot()
        // "a" at 1 minute is the same play under another ID.
        incoming.entries = [
            GuestHistoryEntry(id: "other-id", song: self.song("a"), playedAt: self.day.addingTimeInterval(-60)),
            play("c", 5),
            play("d", 30),
        ]

        let added = GuestLibraryMerge.merge(incoming, into: &history, limit: 3)

        #expect(history.entries.map(\.song.videoId) == ["a", "c", "b"])
        #expect(added == 1)
    }

    @Test("GuestLibrary.merge saves what it adds and counts history")
    func guestLibraryMergeSaves() {
        let library = GuestLibrary(store: GuestLibraryStore(directory: nil))
        let revision = library.revision
        var incoming = GuestLibrarySnapshot()
        incoming.likedSongs = [self.liked("a", minutesAgo: 1)]
        var history = GuestHistorySnapshot()
        history.videoEntries = [GuestWatchEntry(id: "w1", video: self.video("v1"), watchedAt: self.day, position: 0, duration: nil)]

        let added = library.merge(library: incoming, history: history)

        #expect(added == GuestLibraryCounts(likedSongs: 1, history: 1))
        #expect(library.likeStatus(videoId: "a") == .like)
        #expect(library.historySnapshot.videoEntries.map(\.video.videoId) == ["v1"])
        #expect(library.revision != revision)
    }

    @Test("GuestLibrary.merge refuses while library.json is protecting itself")
    func mergeRefusesReadOnlyLibrary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("not json".utf8).write(to: directory.appendingPathComponent("library.json"))
        let library = GuestLibrary(store: GuestLibraryStore(directory: directory))
        var incoming = GuestLibrarySnapshot()
        incoming.likedSongs = [self.liked("a", minutesAgo: 1)]

        #expect(library.merge(library: incoming, history: GuestHistorySnapshot()) == nil)
        #expect(library.snapshot.likedSongs.isEmpty)
        #expect(try Data(contentsOf: directory.appendingPathComponent("library.json")) == Data("not json".utf8))
    }

    // MARK: - Library file

    @Test("A library file reads back as it was written")
    func archiveRoundTrips() throws {
        var library = GuestLibrarySnapshot()
        library.likedSongs = [self.liked("a", minutesAgo: 1)]
        library.playlists = [self.playlist("road", songs: ["a"])]
        library.channels = [self.channel("UC-one")]
        var history = GuestHistorySnapshot()
        history.entries = [GuestHistoryEntry(id: "p1", song: self.song("a"), playedAt: self.day)]
        let archive = GuestLibraryArchive(library: library, history: history, exportedAt: self.day)

        let data = try archive.encoded()
        let decoded = try GuestLibraryArchive.decode(data)

        #expect(decoded == archive)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains(#""format" : "specto.guest-library""#))
    }

    @Test("Other JSON isn't read as a library file")
    func archiveRejectsOtherJSON() {
        #expect(throws: GuestLibraryArchive.ReadError.notALibraryFile) {
            try GuestLibraryArchive.decode(Data(#"[{"title":"Watched something"}]"#.utf8))
        }
        #expect(throws: GuestLibraryArchive.ReadError.notALibraryFile) {
            try GuestLibraryArchive.decode(Data(#"{"format":"specto.guest-library","version":1}"#.utf8))
        }
        #expect(throws: GuestLibraryArchive.ReadError.notALibraryFile) {
            try GuestLibraryArchive.decode(Data("not json".utf8))
        }
    }

    @Test("A file from a newer Specto is refused rather than read in part")
    func archiveRejectsNewerVersions() throws {
        #expect(throws: GuestLibraryArchive.ReadError.newerVersion) {
            try GuestLibraryArchive.decode(Data(#"{"format":"specto.guest-library","version":2}"#.utf8))
        }
        var library = GuestLibrarySnapshot()
        library.version = GuestLibrarySnapshot.currentVersion + 1
        let data = try GuestLibraryArchive(library: library, history: GuestHistorySnapshot(), exportedAt: self.day).encoded()
        #expect(throws: GuestLibraryArchive.ReadError.newerVersion) {
            try GuestLibraryArchive.decode(data)
        }
    }

    @Test("The suggested file name carries the local date")
    func suggestedFileName() throws {
        let timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))
        // 2023-11-14 22:13 UTC is already the 15th in Auckland.
        #expect(GuestLibraryArchive.suggestedFileName(on: self.day, timeZone: timeZone) == "Specto Guest Library 2023-11-15.json")
    }
}
