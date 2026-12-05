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

    @Test("An own playlist with the same ID gets the songs it lacks, each as often as the import has it")
    func playlistsMergeByID() {
        var library = GuestLibrarySnapshot()
        library.playlists = [self.playlist("road", songs: ["a", "b"])]
        var incoming = GuestLibrarySnapshot()
        incoming.playlists = [self.playlist("road", songs: ["b", "c", "c"]), self.playlist("gym", songs: ["d"])]

        let added = GuestLibraryMerge.merge(incoming, into: &library)

        #expect(added.playlists == 1)
        #expect(library.playlists.map(\.id) == [GuestPlaylistID.prefix + "road", GuestPlaylistID.prefix + "gym"])
        #expect(library.playlists[0].entries.map(\.song.videoId) == ["a", "b", "c", "c"])
    }

    @Test("A playlist ends the same whether or not it existed before the import")
    func repeatedSongsMergeTheSameWay() {
        let archived = self.playlist("road", songs: ["a", "a", "b"])
        var empty = GuestLibrarySnapshot()
        var existing = GuestLibrarySnapshot()
        existing.playlists = [self.playlist("road", songs: ["a"])]
        var incoming = GuestLibrarySnapshot()
        incoming.playlists = [archived]

        GuestLibraryMerge.merge(incoming, into: &empty)
        GuestLibraryMerge.merge(incoming, into: &existing)
        let again = GuestLibraryMerge.merge(incoming, into: &existing)

        #expect(empty.playlists[0].entries.map(\.song.videoId) == ["a", "a", "b"])
        #expect(existing.playlists[0].entries.map(\.song.videoId) == ["a", "a", "b"])
        #expect(again.isEmpty)
    }

    @Test("A song added back after the Guest removed its first occurrence gets an entry ID of its own")
    func readdedOccurrenceGetsItsOwnID() throws {
        let entries = ["e1", "e2"].map { GuestPlaylist.Entry(id: $0, song: self.song("a"), addedAt: self.day) }
        let archived = GuestPlaylist(
            id: GuestPlaylistID.prefix + "road",
            title: "Road",
            description: nil,
            createdAt: self.day,
            updatedAt: self.day,
            entries: entries
        )
        var kept = archived
        kept.entries.removeFirst()
        var library = GuestLibrarySnapshot()
        library.playlists = [kept]
        var incoming = GuestLibrarySnapshot()
        incoming.playlists = [archived]

        GuestLibraryMerge.merge(incoming, into: &library)
        let again = GuestLibraryMerge.merge(incoming, into: &library)

        let ids = try #require(library.playlists.first).entries.map(\.id)
        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
        #expect(ids.first == "e2")
        #expect(again.isEmpty)
    }

    @Test("A playlist under one ID in both apps' lists is created once, with the videos of both")
    func planCreatesEachPlaylistOnce() {
        let id = GuestPlaylistID.prefix + "google-PLboth"
        var library = GuestLibrarySnapshot()
        library.playlists = [GuestPlaylist(
            id: id,
            title: "Both",
            description: nil,
            createdAt: self.day,
            updatedAt: self.day,
            entries: [GuestPlaylist.Entry(id: "e1", song: self.song("a"), addedAt: self.day)]
        )]
        library.videoPlaylists = [GuestVideoPlaylist(
            id: id,
            title: "Both",
            createdAt: self.day,
            updatedAt: self.day,
            entries: ["a", "v1"].map { GuestVideoPlaylist.Entry(id: "e-\($0)", video: self.video($0), addedAt: self.day) }
        )]

        let plan = GuestLibraryUploadPlan(library: library)

        let creates = plan.items.compactMap { item -> [String]? in
            guard case let .createPlaylist(_, _, _, videoIds) = item else { return nil }
            return videoIds
        }
        #expect(creates == [["a", "v1"]])
        #expect(plan.counts.playlists == 1)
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

    @Test("A play read back from a library file matches the play it was written from")
    func historyMatchesToTheSecond() throws {
        var history = GuestHistorySnapshot()
        let played = self.day.addingTimeInterval(0.123)
        history.entries = [GuestHistoryEntry(id: "p1", song: self.song("a"), playedAt: played)]
        history.videoEntries = [GuestWatchEntry(id: "w1", video: self.video("v1"), watchedAt: played, position: 30, duration: 60)]
        let data = try GuestLibraryArchive(library: GuestLibrarySnapshot(), history: history, exportedAt: self.day).encoded()
        let archived = try GuestLibraryArchive.decode(data).history

        let added = GuestLibraryMerge.merge(archived, into: &history, limit: 100)

        #expect(added == 0)
        #expect(history.entries.count == 1)
        #expect(history.videoEntries.count == 1)
    }

    @Test("A newer imported watch without a position keeps the Guest's")
    func importedWatchKeepsThePosition() {
        var history = GuestHistorySnapshot()
        history.videoEntries = [GuestWatchEntry(id: "w1", video: self.video("v1"), watchedAt: self.day, position: 180, duration: 600)]
        var incoming = GuestHistorySnapshot()
        incoming.videoEntries = [
            GuestWatchEntry(id: "t1", video: self.video("v1"), watchedAt: self.day.addingTimeInterval(3600), position: 0, duration: nil),
            GuestWatchEntry(id: "t2", video: self.video("v2"), watchedAt: self.day.addingTimeInterval(3600), position: 0, duration: nil),
        ]

        GuestLibraryMerge.merge(incoming, into: &history, limit: 100)

        #expect(history.videoEntries.map(\.id) == ["t1", "t2", "w1"])
        #expect(history.videoEntries[0].position == 180)
        #expect(history.videoEntries[0].duration == 600)
        #expect(history.videoEntries[1].position == 0)
    }

    @Test("An imported watch takes the newest entry's position, even when it started over")
    func importedWatchTakesTheNewestPosition() {
        var history = GuestHistorySnapshot()
        history.videoEntries = [
            GuestWatchEntry(id: "w2", video: self.video("v1"), watchedAt: self.day, position: 0, duration: 600),
            GuestWatchEntry(id: "w1", video: self.video("v1"), watchedAt: self.day.addingTimeInterval(-3600), position: 180, duration: 600),
        ]
        var incoming = GuestHistorySnapshot()
        incoming.videoEntries = [
            GuestWatchEntry(id: "t1", video: self.video("v1"), watchedAt: self.day.addingTimeInterval(3600), position: 0, duration: nil),
        ]

        GuestLibraryMerge.merge(incoming, into: &history, limit: 100)

        #expect(history.videoEntries.first?.id == "t1")
        #expect(history.videoEntries.first?.position == 0)
        #expect(history.videoEntries.first?.duration == 600)
    }

    @Test("GuestLibrary.merge saves what it adds and counts history")
    func guestLibraryMergeSaves() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = GuestLibrary(store: GuestLibraryStore(directory: directory))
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

        // Written to disk, not only held in memory.
        library.flush()
        let reloaded = GuestLibrary(store: GuestLibraryStore(directory: directory))
        reloaded.loadIfNeeded()
        #expect(reloaded.snapshot.likedSongs.map(\.song.videoId) == ["a"])
        #expect(reloaded.historySnapshot.videoEntries.map(\.video.videoId) == ["v1"])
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
