import Foundation
import Testing
@testable import Specto

/// Reading Google Takeout's YouTube files (ADR-0072). Every sample here is
/// synthetic, shaped after Google's Data Portability schema reference for
/// YouTube; the IDs are made up and no real export was used.
@Suite(.tags(.service))
struct TakeoutImporterTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func file(_ name: String, _ text: String) -> TakeoutImporter.SourceFile {
        TakeoutImporter.SourceFile(name: name, data: Data(text.utf8))
    }

    private func read(
        _ files: [TakeoutImporter.SourceFile],
        destination: TakeoutImporter.PlaylistDestination = .music
    ) -> TakeoutImport {
        TakeoutImporter.read(files: files, destination: destination, librarySongsTitle: "Library Songs", now: self.now)
    }

    // MARK: - CSV

    @Test("CSV fields can be quoted, hold commas, quotes, and line breaks")
    func csvQuoting() {
        let rows = TakeoutCSV.rows(in: "\u{FEFF}a,\"b, c\",\"say \"\"hi\"\"\"\r\n\"two\nlines\",x,\n\nlast")
        #expect(rows == [["a", "b, c", "say \"hi\""], ["two\nlines", "x", ""], ["last"]])
    }

    // MARK: - Subscriptions

    @Test("Subscriptions are read with English headers")
    func subscriptionsWithEnglishHeaders() {
        let result = self.read([self.file("subscriptions.csv", """
        Channel ID,Channel URL,Channel Title
        UCaaaaaaaaaaaaaaaaaaaaa1,http://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaa1,Cooking With Test
        UCaaaaaaaaaaaaaaaaaaaaa2,http://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaa2,"Science, Daily"
        """)])

        #expect(result.library.channels.map(\.channelId) == ["UCaaaaaaaaaaaaaaaaaaaaa1", "UCaaaaaaaaaaaaaaaaaaaaa2"])
        #expect(result.library.channels.map(\.name) == ["Cooking With Test", "Science, Daily"])
        // The file's order is kept once the list is sorted newest first.
        #expect(result.library.channels[0].subscribedAt > result.library.channels[1].subscribedAt)
    }

    @Test("Files are recognized by what they hold, so translated names and headers work")
    func translatedFilesAreRecognized() {
        let result = self.read([
            self.file("odběry.csv", """
            ID kanálu,Adresa URL kanálu,Název kanálu
            UCbbbbbbbbbbbbbbbbbbbbb1,http://www.youtube.com/channel/UCbbbbbbbbbbbbbbbbbbbbb1,Kanál
            """),
            self.file("Výlet-videa.csv", """
            ID videa,Časová značka vytvoření videa v playlistu
            vid00000001,2024-03-01T10:00:00+00:00
            """),
        ])

        #expect(result.library.channels.map(\.channelId) == ["UCbbbbbbbbbbbbbbbbbbbbb1"])
        #expect(result.library.playlists.map(\.title) == ["Výlet-videa"])
    }

    // MARK: - Playlists

    @Test("A playlist's videos become an own playlist named after its file, with IDs from the playlists list")
    func playlistsWithVideos() throws {
        let result = self.read([
            self.file("playlists.csv", """
            Playlist ID,Add new videos to top,Playlist Title (Original),Playlist Title (Original Language),Playlist Create Timestamp,Playlist Update Timestamp,Playlist Video Order,Playlist Visibility
            PLtest0000000000000001,False,Road Trip,en,2023-02-10T00:00:00+00:00,2024-03-02T00:00:00+00:00,Manual,Private
            """),
            self.file("Road Trip-videos.csv", """
            Video ID,Playlist Video Creation Timestamp
            vid00000001,2024-03-01T10:00:00+00:00
            vid00000002,2024-03-02T11:30:00+00:00
            vid00000001,2024-03-03T09:00:00+00:00
            """),
        ])

        let playlist = try #require(result.library.playlists.first)
        #expect(playlist.id == GuestPlaylistID.prefix + "takeout-PLtest0000000000000001")
        #expect(playlist.title == "Road Trip")
        #expect(playlist.entries.map(\.song.videoId) == ["vid00000001", "vid00000002"])
        let allPlaceholders = playlist.entries.allSatisfy(\.song.isGuestPlaceholder)
        #expect(allPlaceholders)
        #expect(playlist.createdAt == ISO8601DateFormatter().date(from: "2023-02-10T00:00:00Z"))
        #expect(result.library.videoPlaylists.isEmpty)
    }

    @Test("Playlists can go to the Guest's YouTube playlists instead")
    func playlistsToYouTube() throws {
        let result = self.read([self.file("Gym-videos.csv", """
        Video ID,Playlist Video Creation Timestamp
        vid00000003,2024-03-01T10:00:00Z
        """)], destination: .video)

        let playlist = try #require(result.library.videoPlaylists.first)
        #expect(playlist.title == "Gym")
        #expect(playlist.entries.map(\.video.videoId) == ["vid00000003"])
        #expect(playlist.entries[0].video.isPlaceholder)
        #expect(result.library.playlists.isEmpty)
    }

    @Test("A playlist the list doesn't name gets the same ID on every import")
    func playlistIDIsStable() {
        let csv = "Video ID,Playlist Video Creation Timestamp\nvid00000003,2024-03-01T10:00:00Z\n"
        let first = self.read([self.file("Gym-videos.csv", csv)])
        let second = self.read([self.file("Gym-videos.csv", csv)])

        #expect(first.library.playlists.map(\.id) == second.library.playlists.map(\.id))
        #expect(first.library.playlists.first?.id.hasPrefix(GuestPlaylistID.prefix + "takeout-") == true)
    }

    @Test("Liked videos, liked music, and Watch Later go to their own lists")
    func specialPlaylists() {
        let header = "Video ID,Playlist Video Creation Timestamp\n"
        let result = self.read([
            self.file("Liked videos-videos.csv", header + "vid00000004,2024-03-01T10:00:00Z\n"),
            self.file("Watch later-videos.csv", header + "vid00000005,2024-03-01T10:00:00Z\n"),
            self.file("Liked music-videos.csv", header + "vid00000006,2024-03-01T10:00:00Z\n"),
        ])

        #expect(result.library.likedVideos.map(\.video.videoId) == ["vid00000004"])
        #expect(result.library.watchLater.map(\.video.videoId) == ["vid00000005"])
        #expect(result.library.likedSongs.map(\.song.videoId) == ["vid00000006"])
        #expect(result.library.playlists.isEmpty)
    }

    @Test("Special lists with translated titles are recognized by their playlist IDs")
    func translatedSpecialPlaylists() {
        let header = "ID videa,Časová značka vytvoření videa v playlistu\n"
        let result = self.read([
            self.file("playlisty.csv", """
            ID playlistu,Přidávat nová videa nahoru,Název playlistu (původní),Jazyk názvu,Vytvořeno,Aktualizováno,Pořadí,Viditelnost
            LLaaaaaaaaaaaaaaaaaaaaaa,False,Líbí se mi,cs,2023-02-10T00:00:00+00:00,2024-03-02T00:00:00+00:00,Manual,Private
            WL,False,Zhlédnout později,cs,2023-02-10T00:00:00+00:00,2024-03-02T00:00:00+00:00,Manual,Private
            LM,False,Oblíbená hudba,cs,2023-02-10T00:00:00+00:00,2024-03-02T00:00:00+00:00,Manual,Private
            PLtest0000000000000021,False,Výlet,cs,2023-02-10T00:00:00+00:00,2024-03-02T00:00:00+00:00,Manual,Private
            """),
            self.file("Výlet-videa.csv", header + "vid00000009,2024-03-01T10:00:00Z\n"),
            self.file("Líbí se mi-videa.csv", header + "vid00000004,2024-03-01T10:00:00Z\n"),
            self.file("Zhlédnout později-videa.csv", header + "vid00000005,2024-03-01T10:00:00Z\n"),
            self.file("Oblíbená hudba-videa.csv", header + "vid00000006,2024-03-01T10:00:00Z\n"),
            // An older export's file names Watch Later in its details row.
            self.file("Später ansehen.csv", """
            Playlist-ID,Kanal-ID,Erstellt,Aktualisiert,Titel,Beschreibung,Sichtbarkeit
            WLaaaaaaaaaaaaaaaaaaaaaa,UCaaaaaaaaaaaaaaaaaaaaa1,2019-01-01 00:00:00 UTC,2019-01-02 00:00:00 UTC,Später ansehen,,Private

            Video-ID,Hinzugefügt
            vid00000008,2019-01-01 12:00:00 UTC
            """),
        ])

        #expect(result.library.likedVideos.map(\.video.videoId) == ["vid00000004"])
        #expect(Set(result.library.watchLater.map(\.video.videoId)) == ["vid00000005", "vid00000008"])
        #expect(result.library.likedSongs.map(\.song.videoId) == ["vid00000006"])
        // The list names the playlist, so the file's translated ending goes.
        #expect(result.library.playlists.map(\.title) == ["Výlet"])
        #expect(result.library.playlists.map(\.id) == [GuestPlaylistID.prefix + "takeout-PLtest0000000000000021"])
    }

    @Test("Same-titled playlists in two exports keep their own IDs")
    func sameTitleInTwoExports() {
        let listing = { (id: String) in
            """
            Playlist ID,Add new videos to top,Playlist Title (Original),Playlist Title (Original Language),Playlist Create Timestamp,Playlist Update Timestamp,Playlist Video Order,Playlist Visibility
            \(id),False,Gym,en,2023-02-10T00:00:00+00:00,2024-03-02T00:00:00+00:00,Manual,Private
            """
        }
        let videos = "Video ID,Playlist Video Creation Timestamp\n"
        let result = self.read([
            TakeoutImporter.SourceFile(name: "playlists.csv", data: Data(listing("PLtest0000000000000011").utf8), folder: "a"),
            TakeoutImporter.SourceFile(name: "Gym-videos.csv", data: Data((videos + "vid00000011,2024-03-01T10:00:00Z\n").utf8), folder: "a"),
            TakeoutImporter.SourceFile(name: "playlists.csv", data: Data(listing("PLtest0000000000000012").utf8), folder: "b"),
            TakeoutImporter.SourceFile(name: "Gym-videos.csv", data: Data((videos + "vid00000012,2024-03-01T10:00:00Z\n").utf8), folder: "b"),
        ])

        let byID = Dictionary(uniqueKeysWithValues: result.library.playlists.map { ($0.id, $0.entries.map(\.song.videoId)) })
        #expect(byID == [
            GuestPlaylistID.prefix + "takeout-PLtest0000000000000011": ["vid00000011"],
            GuestPlaylistID.prefix + "takeout-PLtest0000000000000012": ["vid00000012"],
        ])
    }

    @Test("Same-titled playlists without IDs are imported separately")
    func sameTitleWithoutIDs() {
        let videos = "Video ID,Playlist Video Creation Timestamp\n"
        let result = self.read([
            TakeoutImporter.SourceFile(name: "Gym-videos.csv", data: Data((videos + "vid00000011,2024-03-01T10:00:00Z\n").utf8), folder: "a"),
            TakeoutImporter.SourceFile(name: "Gym-videos.csv", data: Data((videos + "vid00000012,2024-03-01T10:00:00Z\n").utf8), folder: "b"),
        ])

        #expect(result.library.playlists.count == 2)
        #expect(Set(result.library.playlists.map(\.id)).count == 2)
        #expect(result.library.playlists.map(\.title) == ["Gym", "Gym"])
    }

    @Test("A playlist without an ID keeps its ID whatever else is imported with it")
    func fallbackIDIgnoresOtherFiles() throws {
        let videos = "Video ID,Playlist Video Creation Timestamp\n"
        let gymA = TakeoutImporter.SourceFile(
            name: "Gym-videos.csv",
            data: Data((videos + "vid00000011,2024-03-01T10:00:00Z\n").utf8),
            folder: "a"
        )
        let gymB = TakeoutImporter.SourceFile(
            name: "Gym-videos.csv",
            data: Data((videos + "vid00000012,2024-03-01T10:00:00Z\n").utf8),
            folder: "b"
        )
        // A later export of the first one, with a song added.
        let gymLater = TakeoutImporter.SourceFile(
            name: "Gym-videos.csv",
            data: Data((videos + "vid00000011,2024-03-01T10:00:00Z\nvid00000013,2024-04-01T10:00:00Z\n").utf8),
            folder: "c"
        )

        let alone = try #require(self.read([gymA]).library.playlists.first?.id)
        let together = self.read([gymA, gymB]).library.playlists.map(\.id)

        #expect(together.count == 2)
        #expect(together.first == alone)
        #expect(together.last != alone)
        #expect(self.read([gymLater]).library.playlists.first?.id == alone)
    }

    @Test("Rows added in the same second give the same ID in either order")
    func fallbackIDIgnoresRowOrder() {
        let videos = "Video ID,Playlist Video Creation Timestamp\n"
        let forward = self.file("Gym-videos.csv", videos + "vid00000021,2024-03-01T10:00:00Z\nvid00000022,2024-03-01T10:00:00Z\n")
        let reversed = self.file("Gym-videos.csv", videos + "vid00000022,2024-03-01T10:00:00Z\nvid00000021,2024-03-01T10:00:00Z\n")
        // Within one second, the earlier time still comes first.
        let early = self.file("Gym-videos.csv", videos + "vid00000022,2024-03-01T10:00:00.5Z\nvid00000021,2024-03-01T10:00:00.2Z\n")
        let late = self.file("Gym-videos.csv", videos + "vid00000021,2024-03-01T10:00:00.5Z\nvid00000022,2024-03-01T10:00:00.2Z\n")

        let forwardID = self.read([forward]).library.playlists.first?.id
        #expect(forwardID != nil)
        #expect(self.read([reversed]).library.playlists.first?.id == forwardID)
        #expect(self.read([early]).library.playlists.first?.id == forwardID)
        #expect(self.read([late]).library.playlists.first?.id != forwardID)
    }

    @Test("An older export's playlist file, details above its videos, is read")
    func olderPlaylistFile() {
        let result = self.read([self.file("Mix.csv", """
        Playlist Id,Channel Id,Time Created,Time Updated,Title,Description,Visibility
        PLtest0000000000000002,UCaaaaaaaaaaaaaaaaaaaaa1,2019-01-01 00:00:00 UTC,2019-01-02 00:00:00 UTC,Mix,,Public

        Video Id,Time Added
        vid00000007,2019-01-01 12:00:00 UTC
        """)])

        #expect(result.library.playlists.map(\.title) == ["Mix"])
        #expect(result.library.playlists.first?.entries.map(\.song.videoId) == ["vid00000007"])
        #expect(result.library.playlists.first?.entries.first?.addedAt == Date(timeIntervalSince1970: 1_546_344_000))
    }

    // MARK: - Music library songs

    @Test("Music library songs become one playlist with their titles and artists")
    func musicLibrarySongs() throws {
        let result = self.read([self.file("music library songs.csv", """
        Video ID,Song Title,Album Title,Artist Name 1,Artist Name 2
        vid00000008,First Song,First Album,Test Artist,
        vid00000009,"Second, Song",Second Album,Test Artist,Guest Artist
        """)])

        let playlist = try #require(result.library.playlists.first)
        #expect(playlist.id == GuestPlaylistID.prefix + "takeout-library-songs")
        #expect(playlist.title == "Library Songs")
        #expect(playlist.entries.map(\.song.title) == ["First Song", "Second, Song"])
        #expect(playlist.entries.map { $0.song.artists.map(\.name) } == [["Test Artist"], ["Test Artist", "Guest Artist"]])
        #expect(!playlist.entries[0].song.isGuestPlaceholder)
    }

    @Test("A translated music library songs file is read by its numbered artist column")
    func translatedLibrarySongs() {
        let result = self.read([self.file("skladby.csv", """
        ID videa,Název skladby,Název alba,Jméno interpreta 1
        vid0000000b,Píseň,Album,Interpret
        """)])

        #expect(result.library.playlists.first?.entries.map(\.song.title) == ["Píseň"])
    }

    @Test("Another per-video file, such as the account's uploads, isn't read as library songs")
    func uploadsAreNotLibrarySongs() {
        let result = self.read([self.file("videos.csv", """
        Video ID,Approx Duration (ms),Video Audio Language,Video Category,Video Description (Original),Channel ID
        vid0000000c,215000,en,Music,A test upload,UCaaaaaaaaaaaaaaaaaaaaa1
        """)])

        #expect(result.counts.isEmpty)
    }

    // MARK: - Watch history

    @Test("Watch history in JSON goes to History, YouTube Music's to the songs' history")
    func watchHistory() throws {
        let result = self.read([self.file("watch-history.json", """
        [
          {
            "header": "YouTube",
            "title": "Watched How Bread Rises",
            "titleUrl": "https://www.youtube.com/watch?v\\u003dvid0000000a",
            "subtitles": [{"name": "Cooking With Test", "url": "https://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaa1"}],
            "time": "2024-05-01T12:00:00.123Z",
            "products": ["YouTube"]
          },
          {
            "header": "YouTube Music",
            "title": "Watched First Song",
            "titleUrl": "https://music.youtube.com/watch?v\\u003dvid0000000b",
            "subtitles": [{"name": "Test Artist - Topic", "url": "https://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaa2"}],
            "time": "2024-05-02T08:00:00Z",
            "products": ["YouTube"]
          },
          {
            "header": "YouTube",
            "title": "Watched https://www.youtube.com/watch?v\\u003dvid0000000c",
            "titleUrl": "https://www.youtube.com/watch?v\\u003dvid0000000c",
            "time": "2024-04-01T12:00:00Z",
            "products": ["YouTube"]
          },
          {
            "header": "YouTube",
            "title": "Watched a video that has been removed",
            "time": "2024-04-02T12:00:00Z",
            "products": ["YouTube"]
          }
        ]
        """)])

        let watches = result.history.videoEntries
        #expect(watches.map(\.video.videoId) == ["vid0000000a", "vid0000000c"])
        #expect(watches[0].video.title == "How Bread Rises")
        #expect(watches[0].video.channelName == "Cooking With Test")
        #expect(watches[0].video.channelId == "UCaaaaaaaaaaaaaaaaaaaaa1")
        #expect(watches[0].position == 0)
        // A video shown by its link is left for the library to fill in.
        #expect(watches[1].video.isPlaceholder)

        let play = try #require(result.history.entries.first)
        #expect(result.history.entries.count == 1)
        #expect(play.song.videoId == "vid0000000b")
        #expect(play.song.title == "First Song")
        #expect(play.song.artists.map(\.name) == ["Test Artist"])
        #expect(play.playedAt == ISO8601DateFormatter().date(from: "2024-05-02T08:00:00Z"))
    }

    @Test("Search history and other JSON are skipped")
    func otherJSONIsSkipped() {
        let result = self.read([
            self.file("search-history.json", """
            [{"header": "YouTube", "title": "Searched for bread", "titleUrl": "https://www.youtube.com/results?search_query\\u003dbread", "time": "2024-05-01T12:00:00Z"}]
            """),
            self.file("settings.json", #"{"theme": "dark"}"#),
        ])

        #expect(result.counts.isEmpty)
    }

    @Test("History saved as HTML is noticed but not read")
    func htmlHistory() {
        let result = self.read([
            self.file("archive_browser.html", "<html><body>Your archive</body></html>"),
            self.file("watch-history.html", #"<a href="https://www.youtube.com/watch?v=vid0000000a">How Bread Rises</a>"#),
        ])

        #expect(result.hasHTMLHistory)
        #expect(result.counts.isEmpty)
    }

    @Test("HTML history is noticed when the part read ends inside a character")
    func htmlHistoryCutInsideACharacter() {
        // The check reads the first 4 MB; "訪" (three bytes) straddles that.
        var data = Data(#"<a href="https://www.youtube.com/watch?v=vid0000000a">"#.utf8)
        data.append(Data(repeating: UInt8(ascii: "a"), count: 4 * 1024 * 1024 - data.count - 1))
        data.append(Data("訪</a>".utf8))

        let result = self.read([TakeoutImporter.SourceFile(name: "watch-history.html", data: data)])

        #expect(result.hasHTMLHistory)
    }

    @Test("A cancelled read stops and returns nothing")
    func cancelledReadReturnsNothing() async {
        let files = [self.file("subscriptions.csv", """
        Channel ID,Channel URL,Channel Title
        UCaaaaaaaaaaaaaaaaaaaaa1,http://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaa1,Cooking With Test
        """)]
        let now = self.now

        let result = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return TakeoutImporter.read(files: files, destination: .music, librarySongsTitle: "Library Songs", now: now)
        }.value

        #expect(result.counts.isEmpty)
    }

    @Test("Unrelated CSV files are skipped")
    func unrelatedCSV() {
        let result = self.read([
            self.file("comments.csv", "Comment ID,Channel ID,Text\nabc,UCaaaaaaaaaaaaaaaaaaaaa1,Nice\n"),
            // The account's own channel file starts with its ID but has no URL after it.
            self.file("channel.csv", "Channel ID,Channel Visibility,Channel Title\nUCaaaaaaaaaaaaaaaaaaaaa9,Public,My Channel\n"),
            self.file("empty.csv", "Channel ID,Channel URL,Channel Title\n"),
        ])

        #expect(result.counts.isEmpty)
    }

    // MARK: - Folders

    @Test("A folder is read with everything in it")
    func readsFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let youtube = root.appendingPathComponent("Takeout/YouTube and YouTube Music", isDirectory: true)
        try FileManager.default.createDirectory(at: youtube.appendingPathComponent("subscriptions"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("""
        Channel ID,Channel URL,Channel Title
        UCaaaaaaaaaaaaaaaaaaaaa1,http://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaa1,Cooking With Test
        """.utf8).write(to: youtube.appendingPathComponent("subscriptions/subscriptions.csv"))
        try Data("not takeout".utf8).write(to: youtube.appendingPathComponent("notes.txt"))

        let result = TakeoutImporter.read(urls: [root], destination: .music, librarySongsTitle: "Library Songs", now: self.now)

        #expect(result.library.channels.map(\.channelId) == ["UCaaaaaaaaaaaaaaaaaaaaa1"])
    }

    @Test("A file that can't be read is counted")
    func unreadableFilesAreCounted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: root.appendingPathComponent("locked.csv").path)
            try? FileManager.default.removeItem(at: root)
        }
        let locked = root.appendingPathComponent("locked.csv")
        try Data("Video ID,Playlist Video Creation Timestamp\n".utf8).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        let result = TakeoutImporter.read(urls: [root], destination: .music, librarySongsTitle: "Library Songs", now: self.now)

        #expect(result.skippedFiles == 1)
    }

    // MARK: - IDs

    @Test("IDs and dates are recognized as Takeout writes them")
    func idsAndDates() throws {
        #expect(TakeoutImporter.isVideoID("vid0000000a"))
        #expect(!TakeoutImporter.isVideoID("vid0000000ab"))
        #expect(TakeoutImporter.isChannelID("UCaaaaaaaaaaaaaaaaaaaaa1"))
        #expect(!TakeoutImporter.isChannelID("PLaaaaaaaaaaaaaaaaaaaaa1"))
        #expect(TakeoutImporter.isPlaylistID("PLtest0000000000000001"))
        #expect(TakeoutImporter.isPlaylistID("LM"))
        #expect(TakeoutImporter.specialList(forPlaylistID: "LLaaaaaaaaaaaaaaaaaaaaaa") == .likedVideos)
        #expect(TakeoutImporter.specialList(forPlaylistID: "WL") == .watchLater)
        #expect(TakeoutImporter.specialList(forPlaylistID: "PLtest0000000000000001") == nil)
        #expect(TakeoutImporter.date(from: "2024-03-01T10:00:00+00:00") != nil)
        #expect(TakeoutImporter.date(from: "2024-03-01T10:00:00.5Z") != nil)
        #expect(TakeoutImporter.date(from: "2024-03-01 10:00:00 UTC") == TakeoutImporter.date(from: "2024-03-01T10:00:00Z"))
        #expect(TakeoutImporter.date(from: "First Album") == nil)
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=vid0000000a&t=10"))
        #expect(TakeoutImporter.videoID(fromWatchURL: url) == "vid0000000a")
        #expect(TakeoutImporter.playlistTitle(fileName: "Road Trip-videos.csv") == "Road Trip")
    }
}
