import Foundation
import Observation
import os
import Testing
@testable import Specto

/// Tests for data models.
@Suite(.tags(.model))
struct ModelTests {
    // MARK: - Song Tests

    @Test("Shows a song's length, with hours when it has them", arguments: [
        (185.0, "3:05"),
        (5000.0, "1:23:20"),
        (nil, "--:--"),
    ] as [(TimeInterval?, String)])
    func songDurationDisplay(duration: TimeInterval?, expected: String) {
        let song = Song(id: "test", title: "Test", artists: [], duration: duration, videoId: "test")
        #expect(song.durationDisplay == expected)
    }

    @Test("Shows a song's artists in one line")
    func songArtistsDisplay() {
        let artists = ["Artist One", "Artist Two", "Artist Three"].map { Artist(id: $0, name: $0) }
        #expect(Song(id: "a", title: "A", artists: artists, videoId: "a").artistsDisplay == "Artist One, Artist Two, Artist Three")
        #expect(Song(id: "b", title: "B", artists: [], videoId: "b").artistsDisplay.isEmpty)
    }

    @Test("Song is Hashable")
    func songHashable() {
        let song1 = Song(
            id: "test",
            title: "Test",
            artists: [],
            album: nil,
            duration: nil,
            thumbnailURL: nil,
            videoId: "test"
        )

        let song2 = Song(
            id: "test",
            title: "Test",
            artists: [],
            album: nil,
            duration: nil,
            thumbnailURL: nil,
            videoId: "test"
        )

        #expect(song1 == song2)

        var set: Set<Song> = []
        set.insert(song1)
        set.insert(song2)
        #expect(set.count == 1)
    }

    @Test("A song whose title or artwork arrives later tells whoever observes it")
    @MainActor
    func laterSongMetadataNotifiesObservers() {
        let player = PlayerService()
        player.currentTrack = Song.placeholder(videoId: "test")
        let notified = OSAllocatedUnfairLock(initialState: false)

        withObservationTracking {
            _ = player.currentTrack
        } onChange: {
            notified.withLock { $0 = true }
        }
        player.currentTrack = Song(
            id: "test",
            title: "Title",
            artists: [],
            album: nil,
            duration: nil,
            thumbnailURL: nil,
            videoId: "test"
        )

        #expect(notified.withLock { $0 })
    }

    // MARK: - Playlist Tests

    @Test(
        "Detects album prefixes correctly",
        arguments: [
            ("OLAK5uy_abc", true),
            ("MPREb_xyz123", true),
            ("PLtest123", false),
        ]
    )
    func playlistIsAlbum(id: String, expectedIsAlbum: Bool) {
        let playlist = Playlist(
            id: id,
            title: "Title",
            description: nil,
            thumbnailURL: nil,
            trackCount: 10,
            author: nil
        )

        #expect(playlist.isAlbum == expectedIsAlbum)
    }

    @Test(
        "Formats track count display correctly",
        arguments: [
            (1, "1 song"),
            (25, "25 songs"),
        ]
    )
    func playlistTrackCountDisplay(count: Int, expected: String) {
        let playlist = Playlist(
            id: "PL1",
            title: "Playlist",
            description: nil,
            thumbnailURL: nil,
            trackCount: count,
            author: nil
        )
        #expect(playlist.trackCountDisplay == expected)
    }

    @Test("Returns empty string for nil track count")
    func playlistTrackCountDisplayNil() {
        let playlist = Playlist(
            id: "PL3",
            title: "No Count",
            description: nil,
            thumbnailURL: nil,
            trackCount: nil,
            author: nil
        )
        #expect(playlist.trackCountDisplay.isEmpty)
    }

    @Test("Decodes legacy artist payload without profile kind")
    func decodeLegacyArtistPayload() throws {
        let data = Data(
            """
            {
              "id": "UC123",
              "name": "Legacy Artist",
              "subtitle": "123 subscribers"
            }
            """.utf8
        )

        let artist = try JSONDecoder().decode(Artist.self, from: data)
        #expect(artist.id == "UC123")
        #expect(artist.name == "Legacy Artist")
        #expect(artist.subtitle == "123 subscribers")
        #expect(artist.profileKind == .unknown)
    }

    @Test("Decodes legacy song payload with artists missing profile kind")
    func decodeLegacySongPayload() throws {
        let data = Data(
            """
            {
              "id": "song-1",
              "title": "Legacy Song",
              "artists": [
                {
                  "id": "UC123",
                  "name": "Legacy Artist"
                }
              ],
              "videoId": "video-1"
            }
            """.utf8
        )

        let song = try JSONDecoder().decode(Song.self, from: data)
        #expect(song.title == "Legacy Song")
        #expect(song.artists.count == 1)
        #expect(song.artists.first?.name == "Legacy Artist")
        #expect(song.artists.first?.profileKind == .unknown)
        #expect(song.isPlayable)
        // Legacy payload predates `isExplicit`; missing field decodes as nil.
        #expect(song.isExplicit == nil)
    }

    @Test("Song Codable round-trip preserves isExplicit")
    func songCodableRoundTripPreservesIsExplicit() throws {
        let original = Song(
            id: "explicit-1",
            title: "Explicit Song",
            artists: [Artist(id: "UC1", name: "Artist")],
            videoId: "explicit-1",
            isExplicit: true
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Song.self, from: data)

        #expect(decoded.isExplicit == true)
        #expect(decoded.title == "Explicit Song")
        #expect(decoded.videoId == "explicit-1")
    }

    @Test("Decodes legacy playlist payload with string author")
    func decodeLegacyPlaylistPayload() throws {
        let data = Data(
            """
            {
              "id": "PL123",
              "title": "Legacy Playlist",
              "description": "A saved playlist",
              "trackCount": 12,
              "author": "Legacy Curator"
            }
            """.utf8
        )

        let playlist = try JSONDecoder().decode(Playlist.self, from: data)
        #expect(playlist.id == "PL123")
        #expect(playlist.title == "Legacy Playlist")
        #expect(playlist.author?.name == "Legacy Curator")
        #expect(playlist.author?.id == Artist.inlineId(for: "Legacy Curator", namespace: "playlist-author"))
        #expect(playlist.author?.profileKind == .unknown)
    }

    // MARK: - PlaylistDetail Tests

    @Test("Creates PlaylistDetail from Playlist")
    func playlistDetailFromPlaylist() {
        let playlist = Playlist(
            id: "PL123",
            title: "Test Playlist",
            description: "A description",
            thumbnailURL: URL(string: "https://example.com/thumb.jpg"),
            trackCount: 5,
            author: Artist.inline(name: "Test Author", namespace: "playlist-author")
        )

        let songs = [
            Song(id: "1", title: "Song 1", artists: [], album: nil, duration: 180, thumbnailURL: nil, videoId: "v1"),
            Song(id: "2", title: "Song 2", artists: [], album: nil, duration: 200, thumbnailURL: nil, videoId: "v2"),
        ]

        let detail = PlaylistDetail(playlist: playlist, tracks: songs, duration: "6:20")

        #expect(detail.id == "PL123")
        #expect(detail.title == "Test Playlist")
        #expect(detail.description == "A description")
        #expect(detail.author?.name == "Test Author")
        #expect(detail.trackCount == 5)
        #expect(detail.tracks.count == 2)
        #expect(detail.duration == "6:20")
    }

    @Test("PlaylistDetail inherits isAlbum from playlist")
    func playlistDetailIsAlbum() {
        let albumPlaylist = Playlist(
            id: "OLAK5uy_abc",
            title: "Album",
            description: nil,
            thumbnailURL: nil,
            trackCount: 10,
            author: nil
        )

        let detail = PlaylistDetail(playlist: albumPlaylist, tracks: [])
        #expect(detail.isAlbum)
    }

    // MARK: - Album Tests

    @Test("Formats multiple artists display")
    func albumArtistsDisplay() {
        let artists = [
            Artist(id: "a1", name: "Artist A"),
            Artist(id: "a2", name: "Artist B"),
        ]

        let album = Album(
            id: "album1",
            title: "Multi-Artist Album",
            artists: artists,
            thumbnailURL: nil,
            year: "2024",
            trackCount: 12
        )

        #expect(album.artistsDisplay == "Artist A, Artist B")
    }

    @Test("Returns empty string for nil artists")
    func albumNoArtistsDisplay() {
        let album = Album(
            id: "album1",
            title: "No Artist Album",
            artists: nil,
            thumbnailURL: nil,
            year: "2024",
            trackCount: 12
        )

        #expect(album.artistsDisplay.isEmpty)
    }

    // MARK: - Artist Tests

    @Test("Direct initializer sets all properties")
    func artistInitializer() {
        let artist = Artist(id: "A1", name: "Test Artist", thumbnailURL: URL(string: "https://example.com/a.jpg"))

        #expect(artist.id == "A1")
        #expect(artist.name == "Test Artist")
        #expect(artist.thumbnailURL?.absoluteString == "https://example.com/a.jpg")
    }

    @Test("Artist is Hashable")
    func artistHashable() {
        let artist1 = Artist(id: "A1", name: "Artist")
        let artist2 = Artist(id: "A1", name: "Artist")

        #expect(artist1 == artist2)

        var set: Set<Artist> = []
        set.insert(artist1)
        set.insert(artist2)
        #expect(set.count == 1)
    }

    @Test("hasNavigableId returns true for UC channel IDs")
    func artistHasNavigableIdWithUCPrefix() {
        let artist = Artist(id: "UCxxxxxxxxxxxxxxxxxxxxxxx", name: "Real Artist")
        #expect(artist.hasNavigableId == true)
    }

    @Test("hasNavigableId returns true for MPLAUC library artist browse IDs")
    func artistHasNavigableIdWithLibraryArtistPrefix() {
        let artist = Artist(id: "MPLAUCxxxxxxxxxxxxxxxxxxxxxxx", name: "Library Artist")
        #expect(artist.hasNavigableId == true)
    }

    @Test("hasNavigableId returns false for SHA256 hash IDs")
    func artistHasNavigableIdWithHashId() {
        // Stable hash IDs generated by ParsingHelpers.stableId() are hex strings
        let artist = Artist(id: "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6", name: "Hash Artist")
        #expect(artist.hasNavigableId == false)
    }

    @Test("hasNavigableId returns false for UUID IDs")
    func artistHasNavigableIdWithUUID() {
        let artist = Artist(id: "550e8400-e29b-41d4-a716-446655440000", name: "UUID Artist")
        #expect(artist.hasNavigableId == false)
    }

    @Test("hasNavigableId returns false for empty ID")
    func artistHasNavigableIdEmpty() {
        let artist = Artist(id: "", name: "No ID Artist")
        #expect(artist.hasNavigableId == false)
    }
}
