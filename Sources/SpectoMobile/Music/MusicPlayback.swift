import Observation
import SwiftUI

// MARK: - MusicPlayback

/// Playing YouTube Music on the iPhone and iPad.
///
/// A song on YouTube Music is a YouTube video, so a song plays in the same player a video does,
/// and the songs after it go into that player's queue. It starts in the mini player, since someone
/// who taps a song wants to hear it and keep browsing; a tap on the mini player opens its page.
/// Settings can have the page come up with the song (`SettingsManager.musicOpensPlayer`).
@MainActor
enum MusicPlayback {
    /// The songs of the list that is playing, by video ID. What plays from here gets the music
    /// player's page and a square cover; anything else is a video.
    private(set) static var songIDs: Set<String> = []

    /// The list that is playing, whole and in its order: what Repeat All starts again.
    private(set) static var list: [YouTubeVideo] = []

    /// The songs as their lists gave them, by video ID: the player holds a song as a video, which
    /// has no album. The music player's page asks for the song of what it shows (`song(for:)`).
    private static var songs: [String: Song] = [:]

    /// The song a video of the player is: the one its list gave, or as much of one as the video
    /// says (its title, its artist), for a song that came by a link.
    static func song(for video: YouTubeVideo) -> Song {
        if let song = self.songs[video.videoId] {
            return song
        }
        let artists = video.channelName.map { [Artist(id: video.channelId ?? "", name: $0)] } ?? []
        return Song(id: video.videoId, title: video.title, artists: artists, thumbnailURL: video.thumbnailURL, videoId: video.videoId)
    }

    static func isSong(_ videoId: String?) -> Bool {
        videoId.map(self.songIDs.contains) ?? false
    }

    /// Plays `songs[index]` now and queues the songs after it.
    static func play(_ songs: [Song], at index: Int, player: YouTubePlayerService, auth: AuthService) {
        let playable = songs.enumerated().filter { $0.element.isPlayable || $0.offset == index }
        guard let start = playable.firstIndex(where: { $0.offset == index }) else { return }
        let videos = playable.map { YouTubeVideo(song: $0.element) }
        self.songIDs = Set(videos.map(\.videoId))
        self.list = videos
        self.songs = Dictionary(playable.map { ($0.element.videoId, $0.element) }) { first, _ in first }
        PlayerPageChoice.shared.start(on: .music)

        player.clearQueue()
        player.play(video: videos[start], usesCookieFreeDataStore: auth.shouldUseCookieFreePlaybackDataStore)
        player.putAwayFromPage()
        for video in videos[(start + 1)...] {
            player.addToQueue(video)
        }
        // Asked for in Settings: the song's page comes up with it, as from a tap on the mini
        // player (or the iPad's player bar).
        if SettingsManager.shared.musicOpensPlayer {
            player.returnToWatchPage()
        }
    }

    /// Counts a song queued by hand among the songs, so that it plays as one when its turn
    /// comes: on the music player's page, in the web player, without the wait for a stream.
    static func noteQueued(_ video: YouTubeVideo, song: Song? = nil) {
        self.songIDs.insert(video.videoId)
        if let song {
            self.songs[video.videoId] = song
        }
    }

    /// Plays a song and then songs like it, as YouTube Music's radio picks them. The song starts
    /// at once; the others are queued when YouTube has named them, unless something else plays
    /// by then. On the song that is playing it goes on from where it is, and only what comes
    /// next is replaced, as on the Mac (`StartRadioContextMenu`).
    static func startRadio(
        from song: Song,
        client: any YTMusicClientProtocol,
        player: YouTubePlayerService,
        auth: AuthService
    ) {
        if player.currentVideo?.videoId == song.videoId {
            let video = YouTubeVideo(song: song)
            self.songIDs = [video.videoId]
            self.list = [video]
            self.songs = [video.videoId: song]
            player.clearQueue()
        } else {
            self.play([song], at: 0, player: player, auth: auth)
        }
        Task {
            guard let radio = try? await client.getRadioQueue(videoId: song.videoId),
                  player.currentVideo?.videoId == song.videoId
            else { return }
            for next in radio where next.videoId != song.videoId && next.isPlayable {
                let video = YouTubeVideo(song: next)
                self.noteQueued(video, song: next)
                // The radio is the list here: Repeat All plays it again, not the one song.
                self.list.append(video)
                player.addToQueue(video)
            }
        }
    }

    /// Says what follows a song that has played to its end while the player repeats, and
    /// returns whether it did. Otherwise the queue goes on as always.
    static func repeatAfterFinish(of videoId: String, player: YouTubePlayerService) -> Bool {
        guard self.isSong(videoId) else { return false }
        // "When this song ends" is the sleep timer's end, not a turn of the list.
        guard SleepTimer.shared.setting != .endOfItem else { return false }
        let mode = MusicRepeat.shared.mode
        switch mode {
        case .off:
            return false
        case .one:
            break
        case .all:
            // More of the list is queued, and plays on by itself.
            guard player.videoQueue.isEmpty, !self.list.isEmpty else { return false }
        }
        let delay = player.queueAdvanceDelay
        Task { @MainActor in
            // A moment later, as the queue's own next song comes: the finish settles first.
            try? await Task.sleep(for: delay)
            // Left alone if something else was started meanwhile, or Play was pressed.
            guard player.currentVideo?.videoId == videoId, !player.isPlaying else { return }
            self.goRound(mode, player: player)
        }
        return true
    }

    /// Next with nothing queued: at the end of a list that repeats it is the list's first
    /// song. Returns whether it was; otherwise the player looks for a related video.
    static func skipToListStart(_ player: YouTubePlayerService) -> Bool {
        guard MusicRepeat.shared.mode == .all, player.videoQueue.isEmpty,
              self.isSong(player.currentVideo?.videoId),
              let first = self.list.first, first.videoId != player.currentVideo?.videoId
        else { return false }
        self.goRound(.all, player: player)
        return true
    }

    private static func goRound(_ mode: MusicRepeat.Mode, player: YouTubePlayerService) {
        if mode == .all, let first = self.list.first, first.videoId != player.currentVideo?.videoId {
            player.advance(to: first)
        } else {
            // The one song again. Play after the end starts it over.
            player.resume()
        }
        guard mode == .all else { return }
        // The queue leaves out what plays and what it already holds.
        for video in self.list {
            player.addToQueue(video)
        }
    }

    /// Plays the songs in a random order.
    static func shuffle(_ songs: [Song], player: YouTubePlayerService, auth: AuthService) {
        guard !songs.isEmpty else { return }
        self.play(songs.shuffled(), at: 0, player: player, auth: auth)
    }

    // MARK: Whole albums and playlists

    /// Plays an album or a playlist from where it is listed, without its page: its songs are
    /// asked for first. Dropped if something else is started while they are on their way.
    static func play(
        collection id: String,
        named title: String,
        album: Album? = nil,
        client: any YTMusicClientProtocol,
        player: YouTubePlayerService,
        auth: AuthService
    ) {
        let intent = player.beginYouTubePlaybackIntent()
        Task {
            let songs = await self.songs(of: id, album: album, client: client)
            guard player.youtubePlaybackIntentGeneration == intent else { return }
            guard let first = songs.firstIndex(where: \.isPlayable) else {
                self.reportFailure(title)
                return
            }
            self.play(songs, at: first, player: player, auth: auth)
        }
    }

    /// Puts an album's songs into the queue in their order: next, or at its end.
    static func queue(
        _ album: Album,
        next: Bool,
        client: any YTMusicClientProtocol,
        player: YouTubePlayerService
    ) {
        Task {
            let songs = await self.songs(of: album.id, album: album, client: client).filter(\.isPlayable)
            guard !songs.isEmpty else {
                self.reportFailure(album.title)
                return
            }
            // Nothing plays any more: there is nothing to queue them behind.
            guard player.currentVideo != nil else { return }
            let videos = songs.map { YouTubeVideo(song: $0) }
            // Each "next" goes before the last, so the last song goes in first.
            for video in next ? videos.reversed() : videos {
                self.noteQueued(video)
                if next {
                    player.playNext(video)
                } else {
                    player.addToQueue(video)
                }
            }
        }
    }

    /// The songs of an album or a playlist: its first page, which is all of nearly every
    /// album. An album's songs get the album's artists and cover, as the Mac queues them.
    private static func songs(of id: String, album: Album?, client: any YTMusicClientProtocol) async -> [Song] {
        guard let response = try? await client.getPlaylist(id: id) else { return [] }
        guard let album else { return response.detail.tracks }
        return QueueSongMetadata.albumSongs(response.detail.tracks, album: album, purpose: .queue)
    }

    private static func reportFailure(_ title: String) {
        YouTubeVideoActions.shared.showToast(message: String(localized: "Couldn't play “\(title)”."), isError: true)
    }
}

extension YouTubeVideo {
    /// The video a song is, with the song's title and artists standing in for a video's.
    init(song: Song) {
        self.init(
            videoId: song.videoId,
            title: song.title,
            channelName: song.artistsDisplay.isEmpty ? nil : song.artistsDisplay,
            channelId: song.artists.first.flatMap { $0.id.hasPrefix("UC") ? $0.id : nil },
            lengthText: song.duration == nil ? nil : song.durationDisplay,
            thumbnailURL: song.thumbnailURL
        )
    }
}

// MARK: - PlayerPage

/// The two pages something that plays can have, whichever of YouTube and YouTube Music it came
/// from: the music player's (the cover, the big buttons) and the video's (the picture, the
/// description, the comments).
enum PlayerPage {
    case music
    case video
}

// MARK: - PlayerPageChoice

/// Which page what plays gets: the page of the part of the app it was started from, the music
/// player's from YouTube Music and the video's from YouTube, until the viewer asks for the other
/// one with the button either page has for it.
@MainActor
@Observable
final class PlayerPageChoice {
    static let shared = PlayerPageChoice()

    /// The page the viewer switched to. It holds for whatever the player goes on to by itself
    /// (the next song of the list, the next video), and is forgotten when they start something
    /// else or close the player.
    private(set) var picked: PlayerPage?

    /// The page of where the viewer started what plays. Like `picked`, it holds for whatever
    /// the player goes on to by itself.
    private(set) var startedOn: PlayerPage?

    /// What was started with no page to go by (the player took it up by itself) gets the page
    /// of its own kind: a song the music player's, a video the video's.
    func page(for videoId: String?) -> PlayerPage {
        self.picked ?? self.startedOn ?? (MusicPlayback.isSong(videoId) ? .music : .video)
    }

    func pick(_ page: PlayerPage) {
        self.picked = page
    }

    /// The viewer started something new, where what plays gets `page`.
    func start(on page: PlayerPage) {
        self.picked = nil
        self.startedOn = page
    }

    func forget() {
        self.picked = nil
        self.startedOn = nil
    }
}

// MARK: - MusicLibraryChanges

/// Counts what the app has changed in the account's YouTube Music library (an artist subscribed
/// to, a podcast added), so that the Library reads its page again when it is next on screen.
@MainActor
@Observable
final class MusicLibraryChanges {
    static let shared = MusicLibraryChanges()

    private(set) var revision = 0

    func note() {
        self.revision += 1
    }
}

// MARK: - Loader

/// Loads one page's worth of something and says how that is going.
@MainActor
@Observable
final class Loader<Value> {
    private(set) var value: Value?
    private(set) var state: LoadingState = .idle

    @ObservationIgnored private var generation = 0

    /// Loads once; later calls do nothing until `reload`.
    func load(_ operation: () async throws -> Value) async {
        guard self.value == nil else { return }
        await self.reload(operation)
    }

    func reload(_ operation: () async throws -> Value) async {
        self.generation += 1
        let generation = self.generation
        if self.value == nil {
            self.state = .loading
        }
        do {
            let value = try await operation()
            guard generation == self.generation else { return }
            self.value = value
            self.state = .loaded
        } catch is CancellationError {
            return
        } catch {
            guard generation == self.generation else { return }
            self.state = .error(LoadingError(from: error))
        }
    }
}
