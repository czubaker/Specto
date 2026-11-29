import Foundation
import Testing
@testable import Specto

// MARK: - PlayerBarLegacyToolbarTests

/// Layouts saved while the window toolbar was one more area of the player bar
/// layout (ADR-0050): the toolbar is fixed now (ADR-0052), so the player
/// controls a user moved up come back to the bar instead of vanishing.
@Suite("Player bar items from the old toolbar", .tags(.model))
struct PlayerBarLegacyToolbarTests {
    private typealias Music = PlayerBarConfiguration<MusicPlayerBarItem>
    private typealias YouTube = PlayerBarConfiguration<YouTubePlayerBarItem>

    private static func decode<Item>(_ json: String, as _: PlayerBarConfiguration<Item>.Type) throws -> PlayerBarConfiguration<Item> {
        try JSONDecoder().decode(PlayerBarConfiguration<Item>.self, from: Data(json.utf8))
    }

    @Test("The standard toolbar's own buttons and spaces leave nothing behind")
    func standardToolbarDropsOut() throws {
        let music = try Self.decode(
            #"{"leading":["artwork","songInfo","like","dislike"],"center":["mixTracks","airPlay","shuffle","previous","playPause","next","repeatMode","volume"],"trailing":["lyrics","queue","video","miniPlayer"],"settingsMenu":[],"toolbar":["back","flexibleSpace","commandBar"],"knownItems":["back"]}"#,
            as: Music.self
        )
        #expect(music == .standard)

        let youtube = try Self.decode(
            #"{"leading":["thumbnail","videoInfo","like","dislike"],"center":["skipBack","playPause","skipForward","volume"],"trailing":["fullView","watchLater","airPlay","captions","settingsMenu","floatOnTop","pictureInPicture"],"settingsMenu":["audioTrack","playbackSpeed","quality"],"toolbar":["back","flexibleSpace","refresh","separator","notifications","space"]}"#,
            as: YouTube.self
        )
        #expect(youtube == .standard)
    }

    @Test("A standard item moved up returns to its place on the bar")
    func standardItemsReturnToTheirPlace() throws {
        // Play/Pause and Lyrics went up to the toolbar.
        let music = try Self.decode(
            #"{"leading":["artwork","songInfo"],"center":["shuffle","previous","next"],"trailing":["queue","miniPlayer"],"settingsMenu":[],"toolbar":["back","playPause","flexibleSpace","lyrics","commandBar"]}"#,
            as: Music.self
        )
        #expect(music.items(in: .center) == [.shuffle, .previous, .playPause, .next])
        #expect(music.items(in: .trailing) == [.lyrics, .queue, .miniPlayer])
        #expect(music.items(in: .leading) == [.artwork, .songInfo])

        // With none of the items before it on the bar, it goes first.
        let first = try Self.decode(
            #"{"leading":[],"center":["volume"],"trailing":[],"settingsMenu":[],"toolbar":["mixTracks"]}"#,
            as: Music.self
        )
        #expect(first.items(in: .center) == [.mixTracks, .volume])
    }

    @Test("Other items go to the side that suits them")
    func otherItemsGoToTheirSide() throws {
        let youtube = try Self.decode(
            #"{"leading":["thumbnail"],"center":["playPause"],"trailing":["fullView"],"settingsMenu":[],"toolbar":["channelInfo","flexibleSpace","nextVideo","share","subscribeIcon","sleepTimer"]}"#,
            as: YouTube.self
        )
        #expect(youtube.items(in: .leading) == [.thumbnail, .channelInfo])
        #expect(youtube.items(in: .center) == [.playPause, .nextVideo, .sleepTimer])
        #expect(youtube.items(in: .trailing) == [.fullView, .share, .subscribeIcon])
    }

    @Test("An item that's on the bar already isn't added again")
    func keepsItemsOnce() throws {
        let music = try Self.decode(
            #"{"leading":["like"],"center":["playPause"],"trailing":[],"settingsMenu":[],"toolbar":["playPause","like"]}"#,
            as: Music.self
        )
        #expect(music.items(in: .leading) == [.like])
        #expect(music.items(in: .center) == [.playPause])
    }

    @Test("Saved again, the layout has no toolbar")
    func encodesWithoutToolbar() throws {
        let saved = #"{"leading":[],"center":[],"trailing":[],"settingsMenu":[],"toolbar":["airPlay"]}"#
        #expect(Music.containsToolbar(Data(saved.utf8)))
        let music = try Self.decode(saved, as: Music.self)
        let data = try JSONEncoder().encode(music)
        #expect(!Music.containsToolbar(data))
        #expect(try JSONDecoder().decode(Music.self, from: data) == music)
        #expect(music.items(in: .center) == [.airPlay])
    }

    @Test("Loading a layout with a toolbar saves it without one")
    @MainActor
    func loadingSavesTheMigration() throws {
        let suiteName = "PlayerBarLegacyToolbarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = SettingsManager.Keys.musicPlayerBar
        defaults.set(Data(#"{"leading":[],"center":["next"],"trailing":[],"settingsMenu":[],"toolbar":["previous"]}"#.utf8), forKey: key)

        let layout = SettingsManager.loadPlayerBar(forKey: key, from: defaults, standard: Music.standard)
        #expect(layout.items(in: .center) == [.previous, .next])
        let stored = try #require(defaults.data(forKey: key))
        #expect(!Music.containsToolbar(stored))
    }

    @Test("Buttons can go in the video settings menu too; sliders, blocks, and spaces can't")
    func settingsMenuRules() {
        var youtube = YouTube.standard
        let airPlayIn = youtube.add(.airPlay, to: .settingsMenu)
        let shareIn = youtube.add(.share, to: .settingsMenu)
        let sleepIn = youtube.add(.sleepTimer, to: .settingsMenu)
        #expect(airPlayIn && shareIn && sleepIn)
        #expect(youtube.items(in: .settingsMenu).contains(.share))
        #expect(!youtube.items(in: .trailing).contains(.airPlay))

        let volumeIn = youtube.add(.volume, to: .settingsMenu)
        let thumbnailIn = youtube.add(.thumbnail, to: .settingsMenu)
        let spaceIn = youtube.add(.space, to: .settingsMenu)
        #expect(!volumeIn && !thumbnailIn && !spaceIn)
    }

    @Test("Every item belongs to a palette group")
    func categories() {
        #expect(YouTubePlayerBarItem.thumbnail.category == .nowPlaying)
        #expect(YouTubePlayerBarItem.airPlay.category == .playback)
        #expect(YouTubePlayerBarItem.captions.category == .videoSettings)
        #expect(MusicPlayerBarItem.lyrics.category == .panels)
        #expect(MusicPlayerBarItem.flexibleSpace.category == .spacing)
    }
}
