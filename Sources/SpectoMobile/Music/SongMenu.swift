import SwiftUI

// MARK: - SongMenuItems

/// What a long press on a song offers, wherever the song is listed: the Mac's song menu, as far
/// as the phone's one player goes.
struct SongMenuItems: View {
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let song: Song
    /// On the music player's page, for the song that plays: without the two that queue it.
    var isNowPlaying = false
    /// Opens the account's playlists, to add the song to one.
    let addToPlaylist: () -> Void

    var body: some View {
        let video = YouTubeVideo(song: self.song)
        if self.song.isPlayable {
            if !self.isNowPlaying {
                // Also with nothing playing, where they play the song, as a video card's do.
                Button(String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
                    self.queue(video, next: true)
                }
                Button(String(localized: "Add to Queue"), systemImage: "text.line.last.and.arrowtriangle.forward") {
                    self.queue(video, next: false)
                }
            }
            Button(String(localized: "Start Radio"), systemImage: "dot.radiowaves.left.and.right") {
                MusicPlayback.startRadio(
                    from: self.song,
                    client: self.services.musicClient,
                    player: self.player,
                    auth: self.authService
                )
            }
        }
        if self.authService.hasPersonalAccount {
            SongRatingItems(song: self.song)
            Button(String(localized: "Add to Playlist"), systemImage: "text.badge.plus", action: self.addToPlaylist)
        }
        Section {
            if let artist = self.song.artists.first(where: \.hasNavigableId) {
                Button(String(localized: "Go to Artist"), systemImage: "music.microphone") {
                    self.router.open(.musicArtist(id: artist.id, name: artist.name))
                }
            }
            if let album = self.song.album, album.hasNavigableId {
                Button(String(localized: "Go to Album"), systemImage: "square.stack") {
                    self.router.open(.musicPlaylist(id: album.id, title: album.title))
                }
            }
        }
        if let url = video.shareURL {
            Section {
                MusicLinkItems(url: url)
            }
        }
    }

    /// With nothing playing, the song plays, as a video does from its card's menu.
    private func queue(_ video: YouTubeVideo, next: Bool) {
        guard self.player.currentVideo != nil else {
            MusicPlayback.play([self.song], at: 0, player: self.player, auth: self.authService)
            return
        }
        MusicPlayback.noteQueued(video, song: self.song)
        if next {
            self.player.playNext(video)
        } else {
            self.player.addToQueue(video)
        }
    }
}

// MARK: - SongRatingItems

/// Like and Dislike in a song's menu, in the Mac's words for them.
///
/// The song that plays is rated through the player, which keeps the rating the button on its
/// page shows; any other song through YouTube Music's own call (`SongLikeStatusManager`), which
/// keeps what the lists know. The lists are told of the first kind too.
private struct SongRatingItems: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player

    let song: Song

    private var isCurrent: Bool {
        self.player.currentVideo?.videoId == self.song.videoId
    }

    private var status: LikeStatus? {
        guard self.isCurrent else { return SongLikeStatusManager.shared.status(for: self.song) }
        return LikeStatus(self.player.currentRating)
    }

    var body: some View {
        let status = self.status
        if status == .like {
            Button(String(localized: "Unlike"), systemImage: "hand.thumbsup.fill") {
                self.rate(.indifferent)
            }
        } else {
            Button(String(localized: "Like"), systemImage: "hand.thumbsup") {
                self.rate(.like)
            }
            if status == .dislike {
                Button(String(localized: "Remove Dislike"), systemImage: "hand.thumbsdown.fill") {
                    self.rate(.indifferent)
                }
            } else {
                Button(String(localized: "Dislike"), systemImage: "hand.thumbsdown") {
                    self.rate(.dislike)
                }
            }
        }
    }

    private func rate(_ status: LikeStatus) {
        let song = self.song
        let likes = SongLikeStatusManager.shared
        guard self.isCurrent else {
            // Registered now, so that two taps keep their order; the answer comes later.
            let rating = likes.enqueueRating(song, status: status, client: self.services.musicClient)
            Task {
                guard await rating.value != status else { return }
                YouTubeVideoActions.shared.showToast(message: String(localized: "Couldn't rate “\(song.title)”."), isError: true)
            }
            return
        }
        let player = self.player
        Task {
            // The player's two buttons toggle: each is pressed only if it gets there.
            switch (status, player.currentRating) {
            case (.like, .dislike), (.like, .none), (.indifferent, .like):
                await player.toggleLike()
            case (.dislike, .like), (.dislike, .none), (.indifferent, .dislike):
                await player.toggleDislike()
            default:
                break
            }
            guard player.currentVideo?.videoId == song.videoId else { return }
            likes.setCachedStatus(LikeStatus(player.currentRating), for: song.videoId)
        }
    }
}

extension LikeStatus {
    /// A video's rating on YouTube as the same rating of a song on YouTube Music.
    init(_ rating: YouTubeRating) {
        self = switch rating {
        case .like: .like
        case .dislike: .dislike
        case .none: .indifferent
        }
    }
}

// MARK: - SongMenu

/// The menu of a song on whatever shows it, with the sheet its Add to Playlist opens.
private struct SongMenu: ViewModifier {
    let song: Song

    @State private var showsPlaylists = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                SongMenuItems(song: self.song) {
                    self.showsPlaylists = true
                }
            }
            .sheet(isPresented: self.$showsPlaylists) {
                // A song is a video, and a YouTube Music playlist a YouTube playlist.
                AddToPlaylistSheet(video: YouTubeVideo(song: self.song))
                    .presentationDetents([.medium, .large])
            }
    }
}

extension View {
    /// A long press offers what can be done with `song`.
    func songMenu(_ song: Song) -> some View {
        self.modifier(SongMenu(song: song))
    }
}
