import AppKit
import SwiftUI
import Testing
@testable import Specto

// MARK: - PlayerBarNavigationTests

@MainActor
@Suite(.serialized, .tags(.model))
struct PlayerBarNavigationTests {
    private static let artist = Artist(id: "UC_TEST_ARTIST", name: "Test Artist")
    private static let albumID = "MPREb_TEST_ALBUM"
    private static let albumPlaylistID = "OLAK5uy_TEST_ALBUM"

    private static func playlist(id: String, libraryTargetId: String? = nil) -> Playlist {
        Playlist(
            id: id,
            title: "Test Album",
            description: nil,
            thumbnailURL: nil,
            trackCount: nil,
            libraryTargetId: libraryTargetId
        )
    }

    // MARK: - Navigation

    @Test("appending(to:) pushes artists and albums onto the path")
    func appendingPushesOntoPath() {
        let store = PathStore()
        let action = PlayerBarNavigationAction.appending(to: store.binding)

        action.openArtist?(Self.artist)
        action.openAlbum?(Self.playlist(id: Self.albumID))

        #expect(store.path.count == 2)
    }

    @Test("The window's bar gets the stack's navigation and the page on top, from the root and from pushed pages")
    func stackContextReachesWindowLevelBar() throws {
        let probe = ContextProbe()
        let window = Self.host(StackHarness(probe: probe)) { probe.context.navigation.openArtist != nil }
        defer { window.close() }

        // On the root: links push onto the stack, no page to keep inert.
        #expect(probe.context.page == nil)
        let rootNavigation = probe.context.navigation
        let rootStackID = try #require(rootNavigation.stackID)

        // Two albums deep: the album on top is the one on screen.
        rootNavigation.openAlbum?(Self.playlist(id: Self.albumID))
        Self.wait { probe.context.page?.albumIDs == [Self.albumID] }
        rootNavigation.openAlbum?(Self.playlist(id: Self.albumPlaylistID))
        Self.wait { probe.context.page?.albumIDs == [Self.albumPlaylistID] }
        #expect(probe.pathCount() == 2)
        #expect(probe.context.page?.albumIDs == [Self.albumPlaylistID])
        // The same stack's action throughout, so the bar isn't told of a new one.
        #expect(Set(probe.changes.compactMap(\.navigation.stackID)) == [rootStackID])

        // An artist over them: its page wins, and no album stays inert.
        probe.context.navigation.openArtist?(Self.artist)
        Self.wait { probe.context.page?.artistID == Self.artist.id }
        #expect(probe.pathCount() == 3)
        // On a failure, the pages the stack reported, in the order it reported them.
        let reported = probe.changes.map { "\($0.page?.artistID ?? $0.page?.albumIDs.sorted().joined() ?? "none")#\($0.pageOrder)" }
        #expect(
            probe.context.page == PlayerBarPageContext.Page(albumIDs: [], artistID: Self.artist.id),
            "reported: \(reported.joined(separator: ", "))"
        )

        // Back to the root.
        probe.popToRoot()
        Self.wait { probe.context.page == nil }
        #expect(probe.context.page == nil)
    }

    @Test("Actions for one stack are equal; another stack's, or none, are not")
    func navigationActionEquality() {
        let store = PathStore()
        let stackID = UUID()
        let first = PlayerBarNavigationAction.appending(to: store.binding, stackID: stackID)
        let second = PlayerBarNavigationAction.appending(to: store.binding, stackID: stackID)
        #expect(first == second)
        #expect(first != PlayerBarNavigationAction.appending(to: store.binding, stackID: UUID()))
        #expect(first != .disabled)
        #expect(PlayerBarNavigationAction.disabled == PlayerBarNavigationAction())
    }

    @Test("The last page that declares itself wins; navigation comes from whoever sets it")
    func contextReduce() {
        let navigation = PlayerBarNavigationAction.appending(to: PathStore().binding, stackID: UUID())
        var value = PlayerBarPageContext(navigation: navigation)
        PlayerBarPageContextKey.reduce(value: &value) {
            PlayerBarPageContext(page: .init(albumIDs: ["A"]))
        }
        PlayerBarPageContextKey.reduce(value: &value) { PlayerBarPageContext() }
        #expect(value.page?.albumIDs == ["A"])
        PlayerBarPageContextKey.reduce(value: &value) {
            PlayerBarPageContext(page: .init(artistID: "UC_B"))
        }
        #expect(value.page == .init(albumIDs: [], artistID: "UC_B"))
        #expect(value.navigation == navigation)
    }

    @Test("The newest page wins in whatever order a stack reports its pages")
    func contextReduceTakesTheNewestPage() {
        let album = PlayerBarPageContext(page: .init(albumIDs: ["A"]), pageOrder: 1)
        let secondAlbum = PlayerBarPageContext(page: .init(albumIDs: ["B"]), pageOrder: 2)
        let artist = PlayerBarPageContext(page: .init(artistID: "UC_C"), pageOrder: 3)
        let orders = [
            [album, secondAlbum, artist],
            // The page being covered reported after the one covering it.
            [album, artist, secondAlbum],
            [artist, secondAlbum, album],
            [secondAlbum, artist, album],
        ]
        for order in orders {
            var value = PlayerBarPageContextKey.defaultValue
            for context in order {
                PlayerBarPageContextKey.reduce(value: &value) { context }
            }
            #expect(value.page == .init(albumIDs: [], artistID: "UC_C"))
        }

        // With the artist gone, the album under it is on top again.
        var value = PlayerBarPageContextKey.defaultValue
        for context in [secondAlbum, album] {
            PlayerBarPageContextKey.reduce(value: &value) { context }
        }
        #expect(value.page?.albumIDs == ["B"])
    }

    // MARK: - Current Route

    @Test("Only album pages report album IDs, including the loaded library alias")
    func albumIDsIncludeLibraryAlias() {
        let route = Self.playlist(id: Self.albumID)
        let detail = PlaylistDetail(playlist: route, tracks: [], libraryTargetId: Self.albumPlaylistID)

        #expect(PlayerBarCurrentRoute.albumIDs(for: route, detail: nil) == [Self.albumID])
        #expect(PlayerBarCurrentRoute.albumIDs(for: route, detail: detail) == [Self.albumID, Self.albumPlaylistID])
        #expect(PlayerBarCurrentRoute.albumIDs(for: Self.playlist(id: "PL_TEST"), detail: nil).isEmpty)
    }

    @Test("An album opened by its OLAK ID also reports the MPRE ID its tracks name")
    func albumIDsIncludeTrackAlbum() {
        let route = Self.playlist(id: Self.albumPlaylistID)
        let album = Album(id: Self.albumID, title: "Test Album", artists: nil, thumbnailURL: nil, year: nil, trackCount: nil)
        let unnamedAlbum = Album(id: UUID().uuidString, title: "Test Album", artists: nil, thumbnailURL: nil, year: nil, trackCount: nil)
        let detail = PlaylistDetail(
            playlist: route,
            tracks: [
                Song(id: "track-1", title: "Track 1", artists: [Self.artist], album: album, videoId: "video-1"),
                Song(id: "track-2", title: "Track 2", artists: [Self.artist], album: unnamedAlbum, videoId: "video-2"),
            ],
            libraryTargetId: Self.albumPlaylistID
        )

        #expect(PlayerBarCurrentRoute.albumIDs(for: route, detail: detail) == [Self.albumPlaylistID, Self.albumID])
    }

    @Test("Album targets match the current page through either album ID")
    func albumMatchesThroughAlias() {
        let routeIDs: Set = [Self.albumID, Self.albumPlaylistID]

        #expect(PlayerBarCurrentRoute.isAlbum(Self.playlist(id: Self.albumID), in: routeIDs))
        #expect(PlayerBarCurrentRoute.isAlbum(Self.playlist(id: Self.albumPlaylistID), in: routeIDs))
        #expect(PlayerBarCurrentRoute.isAlbum(
            Self.playlist(id: Self.albumID, libraryTargetId: Self.albumPlaylistID),
            in: [Self.albumPlaylistID]
        ))
        #expect(!PlayerBarCurrentRoute.isAlbum(Self.playlist(id: "MPREb_OTHER_ALBUM"), in: routeIDs))
        #expect(!PlayerBarCurrentRoute.isAlbum(Self.playlist(id: Self.albumID), in: []))
    }

    @Test("Artist targets match the current page by channel or library artist ID")
    func artistMatchesChannelID() {
        let libraryArtist = Artist(id: "MPLA\(Self.artist.id)", name: Self.artist.name)

        #expect(PlayerBarCurrentRoute.isArtist(Self.artist, routeArtistID: Self.artist.id))
        #expect(PlayerBarCurrentRoute.isArtist(libraryArtist, routeArtistID: Self.artist.id))
        #expect(!PlayerBarCurrentRoute.isArtist(Self.artist, routeArtistID: "UC_OTHER_ARTIST"))
        #expect(!PlayerBarCurrentRoute.isArtist(Self.artist, routeArtistID: nil))
    }

    // MARK: - Hosting

    private static func wait(until isReady: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !isReady(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private static func host(_ view: some View, until isReady: () -> Bool) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()

        // The first hosted window in a test process can take seconds to warm up.
        let deadline = Date().addingTimeInterval(30)
        while !isReady(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return window
    }
}

// MARK: - PathStore

@MainActor
private final class PathStore {
    var path = NavigationPath()

    var binding: Binding<NavigationPath> {
        Binding(get: { self.path }, set: { self.path = $0 })
    }
}

// MARK: - ContextProbe

@MainActor
private final class ContextProbe {
    var context = PlayerBarPageContext()
    var changes: [PlayerBarPageContext] = []
    var pathCount: () -> Int = { 0 }
    var popToRoot: () -> Void = {}
}

// MARK: - StackHarness

/// A music section as the pages build one, read where
/// `musicPlayerBarInset()` reads it: around the stack.
private struct StackHarness: View {
    let probe: ContextProbe
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: self.$path) {
            Text(verbatim: "root")
                .navigationDestination(for: Playlist.self) { playlist in
                    Text(playlist.title).playerBarPage(albumIDs: [playlist.id])
                }
                .navigationDestination(for: Artist.self) { artist in
                    Text(artist.name).playerBarPage(artistID: artist.id)
                }
        }
        .playerBarMusicNavigation(path: self.$path)
        .onPreferenceChange(PlayerBarPageContextKey.self) { context in
            self.probe.context = context
            self.probe.changes.append(context)
        }
        .onAppear {
            self.probe.pathCount = { self.path.count }
            self.probe.popToRoot = { self.path = NavigationPath() }
        }
    }
}
