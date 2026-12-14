import Foundation
import Testing
@testable import Specto

@Suite("PlayerBarConfiguration", .tags(.model))
struct PlayerBarConfigurationTests {
    private typealias Music = PlayerBarConfiguration<MusicPlayerBarItem>
    private typealias YouTube = PlayerBarConfiguration<YouTubePlayerBarItem>

    @Test("The standard layouts are the bars as they shipped")
    func standardLayouts() {
        #expect(Music.standard.items(in: .leading) == [.artwork, .songInfo, .like, .dislike])
        #expect(Music.standard.items(in: .center) == [.mixTracks, .airPlay, .shuffle, .previous, .playPause, .next, .repeatMode, .volume])
        #expect(Music.standard.items(in: .trailing) == [.lyrics, .queue, .video, .miniPlayer])
        #expect(Music.standard.items(in: .settingsMenu).isEmpty)

        #expect(YouTube.standard.items(in: .leading) == [.thumbnail, .videoInfo, .like, .dislike])
        #expect(YouTube.standard.items(in: .center) == [.skipBack, .playPause, .skipForward, .volume])
        #expect(YouTube.standard.items(in: .trailing) == [
            .fullView, .watchLater, .airPlay, .captions, .settingsMenu, .floatOnTop, .pictureInPicture,
        ])
        #expect(YouTube.standard.items(in: .settingsMenu) == [.audioTrack, .playbackSpeed, .quality])
    }

    @Test("Building drops repeats and items in areas they can't sit in, but keeps repeated spaces")
    func initSanitizes() {
        let layout = YouTube(
            leading: [.thumbnail, .thumbnail, .space],
            center: [.videoInfo, .playPause, .space, .space],
            trailing: [.playPause],
            settingsMenu: [.volume, .quality]
        )

        #expect(layout.items(in: .leading) == [.thumbnail, .space])
        // The title block can't sit above the timeline.
        #expect(layout.items(in: .center) == [.playPause, .space, .space])
        #expect(layout.items(in: .trailing).isEmpty)
        // A slider can't go in the settings menu.
        #expect(layout.items(in: .settingsMenu) == [.quality])
    }

    @Test("Adding an item that's already placed moves it; adding a space adds another")
    func addMovesOrRepeats() {
        var layout = Music.standard

        let changed1 = layout.add(.lyrics, to: .leading, at: 0)
        #expect(changed1)
        #expect(layout.items(in: .leading).first == .lyrics)
        #expect(!layout.items(in: .trailing).contains(.lyrics))

        let changed2 = layout.add(.space, to: .trailing)
        #expect(changed2)
        let changed3 = layout.add(.space, to: .trailing, at: 0)
        #expect(changed3)
        #expect(layout.items(in: .trailing) == [.space, .queue, .video, .miniPlayer, .space])
    }

    @Test("An item can't be added or moved where it isn't allowed")
    func disallowedAreasRefused() {
        var layout = Music.standard

        let changed4 = layout.add(.artwork, to: .center)
        #expect(!changed4)
        let changed5 = layout.move(from: .leading, at: 0, to: .center)
        #expect(!changed5)
        let changed6 = layout.add(.lyrics, to: .settingsMenu)
        #expect(!changed6)
        #expect(layout == Music.standard)
    }

    @Test("Moving within an area lands before the item at the target index")
    func moveWithinArea() {
        var layout = Music.standard

        // shuffle (2) before next (5): after taking it out, next sits at 4.
        let changed7 = layout.move(from: .center, at: 2, to: .center, at: 5)
        #expect(changed7)
        #expect(layout.items(in: .center) == [.mixTracks, .airPlay, .previous, .playPause, .shuffle, .next, .repeatMode, .volume])

        // And back to the front.
        let changed8 = layout.move(from: .center, at: 4, to: .center, at: 0)
        #expect(changed8)
        #expect(layout.items(in: .center).first == .shuffle)

        // A missing source index changes nothing.
        let changed9 = layout.move(from: .center, at: 99, to: .center, at: 0)
        #expect(!changed9)
    }

    @Test("Moving across areas, and into and out of the settings menu")
    func moveAcrossAreas() {
        var layout = YouTube.standard

        let changed10 = layout.move(from: .settingsMenu, at: 1, to: .trailing, at: 0)
        #expect(changed10)
        #expect(layout.items(in: .trailing).first == .playbackSpeed)
        #expect(layout.items(in: .settingsMenu) == [.audioTrack, .quality])

        let changed11 = layout.move(from: .trailing, at: 4, to: .settingsMenu, at: 0)
        #expect(changed11)
        #expect(layout.items(in: .settingsMenu).first == .captions)
    }

    @Test("Removing by position takes off one item, a single space among repeats")
    func removeByPosition() {
        var layout = Music(leading: [.artwork], center: [.space, .playPause, .space], trailing: [])

        layout.remove(from: .center, at: 2)
        #expect(layout.items(in: .center) == [.space, .playPause])
        layout.remove(from: .center, at: 9)
        #expect(layout.items(in: .center) == [.space, .playPause])
    }

    @Test("The palette offers what's not placed, and spaces always")
    func paletteItems() {
        let layout = Music.standard
        #expect(layout.paletteItems == [.share, .volumeSlider, .sleepTimer, .space, .flexibleSpace])

        var trimmed = layout
        trimmed.remove(from: .trailing, at: 3)
        #expect(trimmed.paletteItems == [.share, .volumeSlider, .miniPlayer, .sleepTimer, .space, .flexibleSpace])
    }

    @Test("A layout survives encoding, and unknown items from other versions are dropped")
    func codableRoundTrip() throws {
        var layout = YouTube.standard
        layout.add(.channelInfo, to: .leading, at: 0)
        layout.add(.flexibleSpace, to: .center, at: 0)
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(YouTube.self, from: data) == layout)

        let fromLater = Data(#"{"leading":["thumbnail","hologram"],"center":["playPause"],"trailing":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(YouTube.self, from: fromLater)
        #expect(decoded.items(in: .leading) == [.thumbnail])
        #expect(decoded.items(in: .center) == [.playPause])
        #expect(decoded.items(in: .settingsMenu).isEmpty)
    }

    @Test("The Volume Slider sits on the bar, never in the settings menu, and isn't in the standard layout")
    func volumeSliderAreas() {
        let barAreas: Set<PlayerBarArea> = [.leading, .center, .trailing]
        #expect(MusicPlayerBarItem.volumeSlider.allowedAreas == barAreas)
        #expect(YouTubePlayerBarItem.volumeSlider.allowedAreas == barAreas)
        #expect(!Music.standard.contains(.volumeSlider))
        #expect(!YouTube.standard.contains(.volumeSlider))
        #expect(YouTube.standard.paletteItems.contains(.volumeSlider))

        var music = Music.standard
        let addedToMusicMenu = music.add(.volumeSlider, to: .settingsMenu)
        #expect(!addedToMusicMenu)
        let addedToMusicBar = music.add(.volumeSlider, to: .trailing, at: 0)
        #expect(addedToMusicBar)
        #expect(music.items(in: .trailing).first == .volumeSlider)
        // The button stays: the slider is added next to it, not in its place.
        #expect(music.contains(.volume))

        var youTube = YouTube.standard
        let addedToYouTubeMenu = youTube.add(.volumeSlider, to: .settingsMenu)
        #expect(!addedToYouTubeMenu)
        let addedToYouTubeBar = youTube.add(.volumeSlider, to: .center)
        #expect(addedToYouTubeBar)
        #expect(youTube.items(in: .center) == [.skipBack, .playPause, .skipForward, .volume, .volumeSlider])
    }

    @Test("The Music bar offers Share like YouTube's, without adding it to anyone's bar")
    func musicShareInPalette() {
        let barAreas: Set<PlayerBarArea> = [.leading, .center, .trailing]
        #expect(Music.standard.paletteItems.contains(.share))
        #expect(!Music.standard.contains(.share))
        #expect(MusicPlayerBarItem.share.allowedAreas == barAreas)
        #expect(!MusicPlayerBarItem.share.isRepeatable)
        #expect(MusicPlayerBarItem.share.category == YouTubePlayerBarItem.share.category)
        #expect(MusicPlayerBarItem.share.title == YouTubePlayerBarItem.share.title)
        #expect(MusicPlayerBarItem.share.systemImage == YouTubePlayerBarItem.share.systemImage)

        var music = Music.standard
        let added = music.add(.share, to: .trailing, at: 0)
        #expect(added)
        #expect(music.items(in: .trailing).first == .share)
        #expect(!music.paletteItems.contains(.share))
    }

    @Test("Only the Volume Slider is a slider, and it's a playback control")
    func volumeSliderKind() {
        #expect(MusicPlayerBarItem.allCases.filter(\.isSlider) == [.volumeSlider])
        #expect(YouTubePlayerBarItem.allCases.filter(\.isSlider) == [.volumeSlider])
        #expect(MusicPlayerBarItem.volumeSlider.category == .playback)
        #expect(YouTubePlayerBarItem.volumeSlider.category == .playback)
        #expect(!MusicPlayerBarItem.volumeSlider.isRepeatable)
        #expect(!YouTubePlayerBarItem.volumeSlider.isRepeatable)
    }

    @Test("A saved Volume Slider decodes where it may sit and is dropped from the settings menu")
    func volumeSliderDecodes() throws {
        let saved = Data(#"{"leading":["artwork"],"center":["playPause","volumeSlider"],"trailing":[],"settingsMenu":[]}"#.utf8)
        let music = try JSONDecoder().decode(Music.self, from: saved)
        #expect(music.items(in: .center) == [.playPause, .volumeSlider])

        let inMenu = Data(#"{"leading":[],"center":["playPause"],"trailing":[],"settingsMenu":["volumeSlider","quality"]}"#.utf8)
        let youTube = try JSONDecoder().decode(YouTube.self, from: inMenu)
        #expect(youTube.items(in: .settingsMenu) == [.quality])
        #expect(!youTube.contains(.volumeSlider))

        var placed = YouTube.standard
        placed.add(.volumeSlider, to: .trailing, at: 0)
        let data = try JSONEncoder().encode(placed)
        #expect(String(bytes: data, encoding: .utf8)?.contains("\"volumeSlider\"") == true)
        #expect(try JSONDecoder().decode(YouTube.self, from: data) == placed)
    }

    @Test("Row items keep their identity when an earlier item hides, and repeated spaces stay distinct")
    func rowIdentityFollowsItems() {
        typealias RowID = PlayerBarRowID<MusicPlayerBarItem>
        let withMix = RowID.ids(for: [.mixTracks, .shuffle, .playPause, .space, .volume, .space])
        let withoutMix = RowID.ids(for: [.shuffle, .playPause, .space, .volume, .space])
        let expectedSpaces = [RowID(item: .space, occurrence: 0), RowID(item: .space, occurrence: 1)]

        #expect(Array(withMix.dropFirst()) == withoutMix)
        #expect(Set(withMix).count == withMix.count)
        #expect(withoutMix.filter { $0.item == .space } == expectedSpaces)
    }
}
