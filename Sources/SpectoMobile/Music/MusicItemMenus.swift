import SwiftUI

// MARK: - MusicLinkItems

/// Share and Copy Link, for anything on YouTube Music that has an address.
struct MusicLinkItems: View {
    let url: URL

    var body: some View {
        ShareLink(item: self.url) {
            Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
        }
        Button(String(localized: "Copy Link"), systemImage: "link") {
            UIPasteboard.general.url = self.url
            HapticService.toggle()
        }
    }
}

// MARK: - AlbumMenuItems

/// What a long press on an album offers, wherever the album is listed: the Mac's album menu,
/// without its favorites, which the phone has none of.
struct AlbumMenuItems: View {
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let album: Album

    var body: some View {
        if self.album.hasNavigableId {
            Button(String(localized: "Play"), systemImage: "play.fill") {
                MusicPlayback.play(
                    collection: self.album.id,
                    named: self.album.title,
                    album: self.album,
                    client: self.services.musicClient,
                    player: self.player,
                    auth: self.authService
                )
            }
            if self.player.currentVideo != nil {
                Button(String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
                    MusicPlayback.queue(self.album, next: true, client: self.services.musicClient, player: self.player)
                }
                Button(String(localized: "Add to Queue"), systemImage: "text.line.last.and.arrowtriangle.forward") {
                    MusicPlayback.queue(self.album, next: false, client: self.services.musicClient, player: self.player)
                }
            }
        }
        if let artist = self.album.artists?.first(where: \.hasNavigableId) {
            Section {
                Button(String(localized: "Go to Artist"), systemImage: "music.microphone") {
                    self.router.open(.musicArtist(id: artist.id, name: artist.name))
                }
            }
        }
        if let url = self.album.shareURL {
            Section {
                MusicLinkItems(url: url)
            }
        }
    }
}

// MARK: - PlaylistMenuItems

/// What a long press on a playlist offers: Play without opening it, and its link. Adding it to
/// the library is on the Mac only.
struct PlaylistMenuItems: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let playlist: Playlist

    var body: some View {
        Button(String(localized: "Play"), systemImage: "play.fill") {
            MusicPlayback.play(
                collection: self.playlist.id,
                named: self.playlist.title,
                client: self.services.musicClient,
                player: self.player,
                auth: self.authService
            )
        }
        if let url = self.playlist.shareURL {
            Section {
                MusicLinkItems(url: url)
            }
        }
    }
}

// MARK: - ArtistMenuItems

/// What a long press on an artist offers: the artist's link.
struct ArtistMenuItems: View {
    let artist: Artist

    var body: some View {
        if let url = self.artist.shareURL {
            MusicLinkItems(url: url)
        }
    }
}
