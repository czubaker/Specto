import Foundation
import SwiftUI
import Testing
@testable import Kaset

// MARK: - PlayerBarToolbarTests

/// The window toolbar as one more area of the player bar layout.
@Suite(.serialized)
struct PlayerBarToolbarTests {
    private typealias Music = PlayerBarConfiguration<MusicPlayerBarItem>
    private typealias YouTube = PlayerBarConfiguration<YouTubePlayerBarItem>

    @Test("The standard layouts keep the toolbar as it was")
    func standardToolbar() {
        #expect(Music.standard.items(in: .toolbar) == [.commandBar])
        #expect(YouTube.standard.items(in: .toolbar) == [.refresh, .notifications])
    }

    @Test("A layout saved before the toolbar was part of it gets the standard toolbar; an emptied one stays empty")
    func decodesMissingToolbar() throws {
        let saved = #"{"leading":["artwork"],"center":["playPause"],"trailing":["lyrics"],"settingsMenu":[]}"#
        let old = try JSONDecoder().decode(Music.self, from: Data(saved.utf8))
        #expect(old.items(in: .toolbar) == [.commandBar])
        #expect(old.items(in: .center) == [.playPause])

        let emptied = #"{"leading":[],"center":[],"trailing":[],"settingsMenu":[],"toolbar":[]}"#
        #expect(try JSONDecoder().decode(Music.self, from: Data(emptied.utf8)).items(in: .toolbar).isEmpty)

        var layout = YouTube.standard
        layout.add(.playPause, to: .toolbar, at: 0)
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(YouTube.self, from: data) == layout)
    }

    @Test("Buttons move between the bar and the toolbar; details blocks and window buttons stay where they belong")
    func placementRules() {
        var music = Music.standard
        let movedUp = music.add(.playPause, to: .toolbar)
        #expect(movedUp)
        #expect(music.items(in: .toolbar) == [.commandBar, .playPause])
        #expect(!music.items(in: .center).contains(.playPause))
        #expect(music.contains(.playPause) && !music.isOnBar(.playPause))

        // Details blocks fit the toolbar; Mix tracks and window buttons don't move.
        let artworkUp = music.add(.artwork, to: .toolbar)
        let mixTracksUp = music.add(.mixTracks, to: .toolbar)
        let commandBarDown = music.add(.commandBar, to: .center)
        let artworkCenter = music.add(.songInfo, to: .center)
        #expect(artworkUp && !mixTracksUp && !commandBarDown && !artworkCenter)
        #expect(music.items(in: .toolbar).contains(.commandBar))

        var youtube = YouTube.standard
        let floatOnTopUp = youtube.add(.floatOnTop, to: .toolbar)
        let refreshDown = youtube.add(.refresh, to: .trailing)
        #expect(!floatOnTopUp && !refreshDown)
        let captionsUp = youtube.add(.captions, to: .toolbar)
        youtube.add(.flexibleSpace, to: .toolbar)
        youtube.add(.flexibleSpace, to: .toolbar)
        #expect(captionsUp)
        #expect(youtube.items(in: .toolbar).filter { $0 == .flexibleSpace }.count == 2)

        let thumbnailUp = youtube.add(.thumbnail, to: .toolbar)
        let detailsUp = youtube.add(.channelInfo, to: .toolbar)
        #expect(thumbnailUp && detailsUp)
    }

    @Test("Buttons can go in the video settings menu too; sliders, blocks, and spaces can't")
    func settingsMenuRules() {
        var youtube = YouTube.standard
        let airPlayIn = youtube.add(.airPlay, to: .settingsMenu)
        let shareIn = youtube.add(.share, to: .settingsMenu)
        let sleepIn = youtube.add(.sleepTimer, to: .settingsMenu)
        #expect(airPlayIn && shareIn && sleepIn)
        #expect(!youtube.isOnBar(.share) || youtube.items(in: .settingsMenu).contains(.share))
        #expect(!youtube.items(in: .trailing).contains(.airPlay))

        let volumeIn = youtube.add(.volume, to: .settingsMenu)
        let thumbnailIn = youtube.add(.thumbnail, to: .settingsMenu)
        let spaceIn = youtube.add(.space, to: .settingsMenu)
        let refreshIn = youtube.add(.refresh, to: .settingsMenu)
        #expect(!volumeIn && !thumbnailIn && !spaceIn && !refreshIn)
    }

    @Test("Flexible Space splits the toolbar into its leading end, middle, and trailing end")
    func toolbarRegions() {
        typealias Toolbar = WindowToolbar<EmptyView>
        #expect(Toolbar.region(ofSegment: 0, count: 1) == .trailing)
        #expect(Toolbar.region(ofSegment: 0, count: 2) == .leading)
        #expect(Toolbar.region(ofSegment: 1, count: 2) == .trailing)
        #expect(Toolbar.region(ofSegment: 1, count: 3) == .middle)
        #expect(Toolbar.region(ofSegment: 2, count: 4) == .middle)
        #expect(Toolbar.region(ofSegment: 3, count: 4) == .trailing)
    }

    @Test("Every item belongs to a palette group")
    func categories() {
        #expect(YouTubePlayerBarItem.thumbnail.category == .nowPlaying)
        #expect(YouTubePlayerBarItem.airPlay.category == .playback)
        #expect(YouTubePlayerBarItem.captions.category == .videoSettings)
        #expect(YouTubePlayerBarItem.refresh.category == .toolbar)
        #expect(MusicPlayerBarItem.lyrics.category == .panels)
        #expect(MusicPlayerBarItem.flexibleSpace.category == .spacing)
    }

    @Test("The watch page's Hide What the Player Bar Shows ignores the toolbar")
    func watchPageIgnoresToolbar() {
        var bar = YouTube.standard
        bar.add(.subscribeIcon, to: .toolbar)
        let layout = YouTubeWatchPageLayout(hiddenElements: [], hidesPlayerBarItems: true)
        #expect(layout.shows(.subscribeButton, playerBar: bar, details: .standard))

        bar.add(.subscribeIcon, to: .trailing)
        #expect(!layout.shows(.subscribeButton, playerBar: bar, details: .standard))
    }
}
