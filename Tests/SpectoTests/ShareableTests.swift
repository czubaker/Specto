import Foundation
import Testing
@testable import Specto

// MARK: - ShareableTests

struct ShareableTests {
    // MARK: - Song Tests

    @Test("Song shareURL has correct format")
    func songShareURL() {
        let song = Song(
            id: "test-song",
            title: "Test Song",
            artists: [Artist(id: "artist1", name: "Test Artist")],
            videoId: "dQw4w9WgXcQ"
        )

        #expect(song.shareURL?.absoluteString == "https://music.youtube.com/watch?v=dQw4w9WgXcQ")
    }

    // MARK: - Playlist Tests

    @Test("Playlist shareURL has correct format")
    func playlistShareURL() {
        let playlist = Playlist(
            id: "PLtest123",
            title: "Test Playlist",
            description: nil,
            thumbnailURL: nil,
            trackCount: 5,
            author: Artist.inline(name: "Test Author", namespace: "playlist-author")
        )

        #expect(playlist.shareURL?.absoluteString == "https://music.youtube.com/playlist?list=PLtest123")
    }

    // MARK: - Album Tests

    @Test("Album with MPRE prefix has shareURL")
    func albumShareURL_MPRE() {
        let album = Album(
            id: "MPREb_test123",
            title: "Thriller",
            artists: [Artist(id: "artist1", name: "Michael Jackson")],
            thumbnailURL: nil,
            year: "1982",
            trackCount: 9
        )

        #expect(album.shareURL?.absoluteString == "https://music.youtube.com/browse/MPREb_test123")
    }

    @Test("Album with OLAK prefix has shareURL")
    func albumShareURL_OLAK() {
        let album = Album(
            id: "OLAK5uy_test456",
            title: "Test Album",
            artists: [Artist(id: "artist1", name: "Test Artist")],
            thumbnailURL: nil,
            year: "2023",
            trackCount: 12
        )

        #expect(album.shareURL?.absoluteString == "https://music.youtube.com/browse/OLAK5uy_test456")
    }

    @Test("Album with UUID ID has nil shareURL")
    func albumShareURL_UUID() {
        let album = Album(
            id: "550e8400-e29b-41d4-a716-446655440000",
            title: "Non-Navigable Album",
            artists: nil,
            thumbnailURL: nil,
            year: nil,
            trackCount: nil
        )

        #expect(album.shareURL == nil)
    }

    // MARK: - Artist Tests

    @Test("Artist with UC prefix has shareURL")
    func artistShareURL_valid() {
        let artist = Artist(
            id: "UCuAXFkgsw1L7xaCfnd5JJOw",
            name: "Taylor Swift",
            thumbnailURL: nil
        )

        #expect(artist.shareURL?.absoluteString == "https://music.youtube.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw")
    }

    @Test("Artist with MPLAUC prefix shares the public channel URL")
    func artistShareURL_libraryArtist() {
        let artist = Artist(
            id: "MPLAUC1234567890",
            name: "Library Taylor",
            thumbnailURL: nil
        )

        #expect(artist.shareURL?.absoluteString == "https://music.youtube.com/channel/UC1234567890")
    }

    @Test("Artist with UUID ID has nil shareURL")
    func artistShareURL_UUID() {
        let artist = Artist(
            id: "550e8400-e29b-41d4-a716-446655440000",
            name: "Unknown Artist",
            thumbnailURL: nil
        )

        #expect(artist.shareURL == nil)
    }

    @Test("Artist without navigable artist prefix has nil shareURL")
    func artistShareURL_invalidPrefix() {
        let artist = Artist(
            id: "some-other-id",
            name: "Invalid Artist",
            thumbnailURL: nil
        )

        #expect(artist.shareURL == nil)
    }
}
