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

    @Test("The standard layouts keep the toolbar as it was: Back at the leading end, the rest at the trailing end")
    func standardToolbar() {
        #expect(Music.standard.items(in: .toolbar) == [.back, .flexibleSpace, .commandBar])
        #expect(YouTube.standard.items(in: .toolbar) == [.back, .flexibleSpace, .refresh, .notifications])
    }

    @Test("A layout saved before the toolbar was part of it gets the standard toolbar; an emptied one stays empty")
    func decodesMissingToolbar() throws {
        let saved = #"{"leading":["artwork"],"center":["playPause"],"trailing":["lyrics"],"settingsMenu":[]}"#
        let old = try JSONDecoder().decode(Music.self, from: Data(saved.utf8))
        #expect(old.items(in: .toolbar) == Music.standard.items(in: .toolbar))
        #expect(old.items(in: .center) == [.playPause])

        let emptied = #"{"leading":[],"center":[],"trailing":[],"settingsMenu":[],"toolbar":[],"knownItems":["back"]}"#
        #expect(try JSONDecoder().decode(Music.self, from: Data(emptied.utf8)).items(in: .toolbar).isEmpty)

        var layout = YouTube.standard
        layout.add(.playPause, to: .toolbar, at: 0)
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(YouTube.self, from: data) == layout)
    }

    @Test("A toolbar saved before Back was an item gets it once, at the leading end")
    func addsBackToOlderToolbars() throws {
        func decoded(_ toolbar: String, known: String? = nil) throws -> [YouTubePlayerBarItem] {
            let knownItems = known.map { #","knownItems":\#($0)"# } ?? ""
            let json = #"{"leading":[],"center":[],"trailing":[],"settingsMenu":[],"toolbar":\#(toolbar)\#(knownItems)}"#
            return try JSONDecoder().decode(YouTube.self, from: Data(json.utf8)).items(in: .toolbar)
        }
        #expect(try decoded(#"["refresh","notifications"]"#) == [.back, .flexibleSpace, .refresh, .notifications])
        #expect(try decoded(#"["thumbnail","flexibleSpace","refresh"]"#) == [.back, .thumbnail, .flexibleSpace, .refresh])
        #expect(try decoded("[]") == [.back, .flexibleSpace])

        // Once saved by a version that has Back, taking it away sticks.
        var layout = YouTube.standard
        layout.remove(from: .toolbar, at: 0)
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(YouTube.self, from: data).items(in: .toolbar) == [.flexibleSpace, .refresh, .notifications])
    }

    @Test("Back and Separator stay in the toolbar; Separator can repeat")
    func backAndSeparator() {
        var youtube = YouTube.standard
        let backDown = youtube.add(.back, to: .leading)
        let separatorDown = youtube.add(.separator, to: .center)
        #expect(!backDown && !separatorDown)

        youtube.add(.separator, to: .toolbar, at: 3)
        youtube.add(.separator, to: .toolbar)
        #expect(youtube.items(in: .toolbar) == [.back, .flexibleSpace, .refresh, .separator, .notifications, .separator])
        #expect(youtube.paletteItems.contains(.separator))
        #expect(!youtube.paletteItems.contains(.back))

        var music = Music.standard
        music.remove(from: .toolbar, at: 0)
        #expect(music.paletteItems.contains(.back))
        #expect(MusicPlayerBarItem.separator.category == .spacing)
        #expect(MusicPlayerBarItem.back.category == .toolbar)
    }

    @Test("Buttons move between the bar and the toolbar; details blocks and window buttons stay where they belong")
    func placementRules() {
        var music = Music.standard
        let movedUp = music.add(.playPause, to: .toolbar)
        #expect(movedUp)
        #expect(music.items(in: .toolbar) == [.back, .flexibleSpace, .commandBar, .playPause])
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
        #expect(youtube.items(in: .toolbar).filter { $0 == .flexibleSpace }.count == 3)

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

    @Test("Items without a background get even gaps: 16pt beside a button, 10pt between two")
    func toolbarSpacing() {
        typealias Spacing = ToolbarSpacing
        #expect(Spacing.slots([.glass, .plain, .plain, .glass], atLeadingEnd: false) == [
            .item(leading: 0, trailing: 0),
            .item(leading: 12, trailing: 5),
            .item(leading: 5, trailing: 12),
            .item(leading: 0, trailing: 0),
        ])
        // After the sidebar's section, where AppKit leaves 12pt instead of 16.
        #expect(Spacing.slots([.plain, .plain], atLeadingEnd: true) == [
            .item(leading: 4, trailing: 5),
            .item(leading: 5, trailing: 0),
        ])
        #expect(Spacing.slots([.plain], atLeadingEnd: false) == [.item(leading: 0, trailing: 0)])
    }

    @Test("Separators add 8pt each beside an item without a background, and split buttons elsewhere")
    func toolbarSeparators() {
        typealias Spacing = ToolbarSpacing
        #expect(Spacing.slots([.glass, .separator, .plain, .separator, .separator, .plain], atLeadingEnd: true) == [
            .item(leading: 0, trailing: 0),
            .absorbed,
            .item(leading: 20, trailing: 5),
            .absorbed,
            .absorbed,
            .item(leading: 21, trailing: 0),
        ])
        #expect(Spacing.slots([.plain, .separator, .glass], atLeadingEnd: false) == [
            .item(leading: 0, trailing: 20),
            .absorbed,
            .item(leading: 0, trailing: 0),
        ])
        #expect(Spacing.slots([.glass, .separator, .separator, .glass], atLeadingEnd: false) == [
            .item(leading: 0, trailing: 0), .spacer, .spacer, .item(leading: 0, trailing: 0),
        ])
        // AppKit ignores the fixed space at the leading end.
        #expect(Spacing.slots([.glass, .separator, .glass], atLeadingEnd: true) == [
            .item(leading: 0, trailing: 0), .gap, .item(leading: 0, trailing: 0),
        ])
        // Nothing on one side, as when the details beside it are hidden: nothing to separate.
        #expect(Spacing.slots([.separator, .glass], atLeadingEnd: false) == [.absorbed, .item(leading: 0, trailing: 0)])
        #expect(Spacing.slots([.glass, .separator], atLeadingEnd: true) == [.item(leading: 0, trailing: 0), .absorbed])
        #expect(Spacing.slots([.plain, .separator], atLeadingEnd: false) == [.item(leading: 0, trailing: 0), .absorbed])
    }

    @Test("Before Liquid Glass, items keep AppKit's spacing and separators draw nothing")
    func toolbarSpacingBeforeLiquidGlass() {
        #expect(ToolbarSpacing.slots([.glass, .separator, .plain, .plain], atLeadingEnd: true, hasLiquidGlass: false) == [
            .item(leading: 0, trailing: 0), .spacer, .item(leading: 0, trailing: 0), .item(leading: 0, trailing: 0),
        ])
    }

    @Test("Toolbar details ask for the width that shows both lines whole")
    @MainActor
    func detailsFittingWidth() {
        typealias Block = YouTubePlayerBarDetailsBlock
        let short = Block.fittingWidth(first: .text("Short", identity: "a"), second: nil)
        let long = Block.fittingWidth(first: .text(String(repeating: "Long title ", count: 10), identity: "b"), second: nil)
        let longSecond = Block.fittingWidth(
            first: .text("Short", identity: "a"),
            second: .text(String(repeating: "Channel ", count: 10), identity: "c")
        )
        #expect(short > 0 && short < 60)
        #expect(long > 400)
        #expect(longSecond > short)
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
