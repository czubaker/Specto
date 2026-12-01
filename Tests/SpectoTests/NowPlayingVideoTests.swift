import Foundation
import Testing
@testable import Specto

/// When the full screen player shows a track's music video in place of its
/// artwork (ADR-0064).
@Suite("Music video in the full screen player", .serialized, .tags(.service))
@MainActor
struct NowPlayingVideoTests {
    private static func song(_ id: String, type: MusicVideoType?) -> Song {
        Song(id: id, title: "Song", artists: [Artist(id: "artist", name: "Artist")], videoId: id, musicVideoType: type)
    }

    /// A player showing the full screen view of a track with a music video.
    private func makePlayer() -> PlayerService {
        let player = PlayerService()
        player.prefersVideoInNowPlaying = true
        player.currentTrack = Self.song("omv", type: .omv)
        player.showFullScreenPlayer = true
        return player
    }

    @Test("A music video shows in place of the artwork")
    func musicVideoShows() {
        let previousSource = SettingsManager.shared.appSource
        defer { SettingsManager.shared.appSource = previousSource }
        SettingsManager.shared.appSource = .music
        let player = self.makePlayer()

        #expect(player.canShowCurrentTrackVideo)
        #expect(player.isNowPlayingVideoVisible)
    }

    @Test("Artwork stays for a song without a video, with video off, or outside the full screen view")
    func artworkStays() {
        let previousSource = SettingsManager.shared.appSource
        defer { SettingsManager.shared.appSource = previousSource }
        SettingsManager.shared.appSource = .music

        let audioOnly = self.makePlayer()
        audioOnly.currentTrack = Self.song("atv", type: .atv)
        #expect(!audioOnly.isNowPlayingVideoVisible)

        let turnedOff = self.makePlayer()
        turnedOff.prefersVideoInNowPlaying = false
        #expect(!turnedOff.isNowPlayingVideoVisible)

        let closed = self.makePlayer()
        closed.showFullScreenPlayer = false
        #expect(!closed.isNowPlayingVideoVisible)
    }

    @Test("The video window keeps the video while it's open")
    func videoWindowKeepsVideo() {
        let previousSource = SettingsManager.shared.appSource
        defer { SettingsManager.shared.appSource = previousSource }
        SettingsManager.shared.appSource = .music
        let player = self.makePlayer()

        player.showVideo = true

        #expect(!player.isNowPlayingVideoVisible)
    }

    @Test("A shown video is held through the switch to video, until a confirmed track change")
    func videoIsHeldUntilTrackChange() {
        let previousSource = SettingsManager.shared.appSource
        defer { SettingsManager.shared.appSource = previousSource }
        SettingsManager.shared.appSource = .music
        let player = self.makePlayer()
        player.nowPlayingVideoDidAppear()

        // Video mode hides the page's Song/Video switch, and the page reports
        // the video as another track.
        player.currentTrack = Self.song("counterpart", type: nil)
        player.currentTrackHasVideo = false
        player.releaseNowPlayingVideoAfterTrackChange()
        #expect(player.isNowPlayingVideoVisible)

        // Once the switch has settled, a confirmed change to a song without a
        // video brings its artwork back.
        player.videoWindowDidClose()
        player.currentTrack = Self.song("next", type: .atv)
        player.releaseNowPlayingVideoAfterTrackChange()
        #expect(!player.isNowPlayingVideoVisible)
    }

    @Test("The choice to show videos is saved")
    func preferenceIsSaved() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: PlayerService.prefersVideoInNowPlayingKey)
        defer { defaults.set(previous, forKey: PlayerService.prefersVideoInNowPlayingKey) }

        PlayerService().prefersVideoInNowPlaying = false

        #expect(PlayerService().prefersVideoInNowPlaying == false)
    }
}
