import Foundation
import Testing
@testable import Specto

// MARK: - TabBarLayoutTests

@Suite("TabBarLayout", .tags(.model))
struct TabBarLayoutTests {
    private typealias Music = TabBarLayout<NavigationItem>
    private typealias YouTube = TabBarLayout<YouTubeNavigationItem>

    @Test("The standard tabs are the ones the redesign chose, the rest available but off")
    func standardTabs() {
        #expect(YouTube.standard.visibleTabs == [.home, .subscriptions, .watchLater, .history, .playlists, .shorts])
        #expect(YouTube.standard.order.suffix(2) == [.explore, .likedVideos])
        #expect(Music.standard.visibleTabs == [.home, .explore, .charts, .likedMusic, .library, .history])
        #expect(Music.standard.order.suffix(3) == [.moodsAndGenres, .newReleases, .podcasts])
        // Search has a toolbar button of its own.
        #expect(!Music.standard.order.contains(.search))
        #expect(!YouTube.standard.order.contains(.search))
    }

    @Test("Tabs turn on and off, but the last one stays")
    func visibility() throws {
        var layout = Music.standard
        let shownPodcasts = layout.setVisible(true, for: .podcasts)
        #expect(shownPodcasts)
        #expect(layout.visibleTabs.last == .podcasts)
        let hidHome = layout.setVisible(false, for: .home)
        #expect(hidHome)
        #expect(!layout.visibleTabs.contains(.home))

        for tab in layout.visibleTabs.dropLast() {
            layout.setVisible(false, for: tab)
        }
        let last = try #require(layout.visibleTabs.first)
        #expect(layout.visibleTabs.count == 1)
        #expect(!layout.canHide(last))
        let hidLast = layout.setVisible(false, for: last)
        #expect(!hidLast)
        #expect(layout.visibleTabs.count == 1)
    }

    @Test("Reordering moves tabs as a list's onMove reports it")
    func reorders() {
        var layout = YouTube.standard
        // Shorts (5) to the front.
        layout.move(fromOffsets: IndexSet(integer: 5), toOffset: 0)
        #expect(layout.visibleTabs == [.shorts, .home, .subscriptions, .watchLater, .history, .playlists])
        // Home (1) after Watch Later: the target index counts it.
        layout.move(fromOffsets: IndexSet(integer: 1), toOffset: 4)
        #expect(layout.order.prefix(4) == [.shorts, .subscriptions, .watchLater, .home])
        // To the very end.
        layout.move(fromOffsets: IndexSet([0, 1]), toOffset: layout.order.count)
        #expect(layout.order.suffix(2) == [.shorts, .subscriptions])
        #expect(layout.order.count == YouTubeNavigationItem.standardOrder.count)
    }

    @Test("A saved layout round-trips")
    func roundTrips() throws {
        var layout = YouTube.standard
        layout.setVisible(true, for: .explore)
        layout.setVisible(false, for: .shorts)
        layout.move(fromOffsets: IndexSet(integer: 6), toOffset: 1)
        let decoded = try JSONDecoder().decode(YouTube.self, from: JSONEncoder().encode(layout))
        #expect(decoded == layout)
    }

    @Test("Decoding drops unknown tabs, appends missing ones, and starts a tab the saving version lacked as it does by default")
    func decodesLeniently() throws {
        // Saved by a version that didn't have Liked Videos or Explore.
        let json = #"{"order":["Shorts","Home","Hologram"],"hidden":["Home"],"knownTabs":["Shorts","Home","Subscriptions","Watch Later","History","Playlists"]}"#
        let layout = try JSONDecoder().decode(YouTube.self, from: Data(json.utf8))
        #expect(layout.order.prefix(2) == [.shorts, .home])
        #expect(Set(layout.order) == Set(YouTubeNavigationItem.standardOrder))
        #expect(!layout.isVisible(.home))
        // Known, not hidden: visible.
        #expect(layout.isVisible(.subscriptions))
        // New to that version: off, as by default.
        #expect(!layout.isVisible(.explore))
        #expect(!layout.isVisible(.likedVideos))
    }

    @Test("A layout with every tab hidden shows the fallback tab")
    func neverEmpty() throws {
        let ids = NavigationItem.standardOrder.map(\.id)
        let json = try JSONEncoder().encode(["order": ids, "hidden": ids, "knownTabs": ids])
        let layout = try JSONDecoder().decode(Music.self, from: json)
        #expect(layout.visibleTabs == [.home])
    }

    @Test("A rearranged YouTube sidebar carries its order over to the tabs")
    func migratesSidebarOrder() throws {
        let saved = Data(#"{"orders": {"collection": ["Playlists", "History", "bogus"], "main": ["Home", "Search", "Subscriptions"]}}"#.utf8)
        let sidebarOrder = try JSONDecoder().decode(YouTubeSidebarOrder.self, from: saved)
        let layout = YouTube.migrating(sidebarOrder: sidebarOrder)
        #expect(layout.visibleTabs == [.home, .subscriptions, .shorts, .playlists, .history, .watchLater])
        #expect(!layout.isVisible(.explore))
        #expect(!layout.isVisible(.likedVideos))

        // A sidebar left as it was gets the standard tabs.
        #expect(YouTube.migrating(sidebarOrder: .standard) == .standard)
        let untouched = Data(#"{"orders": {"main": ["Search", "Home", "Subscriptions"]}}"#.utf8)
        #expect(try YouTube.migrating(sidebarOrder: JSONDecoder().decode(YouTubeSidebarOrder.self, from: untouched)) == .standard)
    }

    @Test("Loading YouTube's tabs prefers saved tabs, then a saved sidebar order")
    @MainActor
    func loadsYouTubeTabs() throws {
        let suiteName = "TabBarLayoutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SettingsManager.loadYouTubeTabs(from: defaults) == .standard)

        defaults.set(Data(#"{"orders": {"discover": ["Shorts", "Explore"]}}"#.utf8), forKey: SettingsManager.Keys.youtubeSidebarOrder)
        let migrated = SettingsManager.loadYouTubeTabs(from: defaults)
        #expect(migrated.visibleTabs == [.home, .subscriptions, .shorts, .watchLater, .history, .playlists])

        var saved = YouTube.standard
        saved.setVisible(true, for: .likedVideos)
        SettingsManager.saveJSON(saved, forKey: SettingsManager.Keys.youtubeTabs, to: defaults)
        #expect(SettingsManager.loadYouTubeTabs(from: defaults) == saved)
    }
}

// MARK: - ToolbarTabBarLayoutTests

@Suite("ToolbarTabBarLayout", .tags(.model))
struct ToolbarTabBarLayoutTests {
    @Test("Every tab shows when they fit; otherwise as many as fit beside More")
    func overflow() {
        let widths: [CGFloat] = [60, 100, 80, 70]
        let insets = 2 * ToolbarTabBarLayout.inset
        #expect(ToolbarTabBarLayout.visibleCount(tabWidths: widths, moreWidth: 50, maxWidth: 310 + insets) == 4)
        // Three tabs and More take 290.
        #expect(ToolbarTabBarLayout.visibleCount(tabWidths: widths, moreWidth: 50, maxWidth: 309 + insets) == 3)
        #expect(ToolbarTabBarLayout.visibleCount(tabWidths: widths, moreWidth: 50, maxWidth: 289 + insets) == 2)
        #expect(ToolbarTabBarLayout.visibleCount(tabWidths: widths, moreWidth: 50, maxWidth: 100) == 0)
        #expect(ToolbarTabBarLayout.visibleCount(tabWidths: [], moreWidth: 50, maxWidth: 0) == 0)
    }

    @Test("The capsule clears the wider end of the toolbar on both sides")
    func maxWidth() {
        let width = ToolbarTabBarLayout.maxWidth(windowWidth: 1000, leadingExtent: 200, trailingExtent: 150)
        #expect(width == 576)
        #expect(ToolbarTabBarLayout.maxWidth(windowWidth: 300, leadingExtent: 200, trailingExtent: 150) == 0)
        let plain = ToolbarTabBarLayout.trailingExtent(showsSourceButton: false, showsNotifications: false)
        #expect(ToolbarTabBarLayout.trailingExtent(showsSourceButton: false, showsNotifications: true) > plain)
        #expect(ToolbarTabBarLayout.trailingExtent(showsSourceButton: true, showsNotifications: false) > plain)
    }

    @Test("The standard tabs fit a 980-point window in English, and the narrowest keeps a tab beside More")
    @MainActor
    func standardTabsFitWideWindows() {
        let trailing = ToolbarTabBarLayout.trailingExtent(showsSourceButton: true, showsNotifications: true)
        let wide = ToolbarTabBarLayout.maxWidth(
            windowWidth: 980,
            leadingExtent: ToolbarTabBarLayout.leadingExtent,
            trailingExtent: trailing
        )
        let narrowest = ToolbarTabBarLayout.maxWidth(
            windowWidth: MainWindowLayout.minimumWidth,
            leadingExtent: ToolbarTabBarLayout.leadingExtent,
            trailingExtent: trailing
        )
        for titles in [
            ["Home", "Subscriptions", "Watch Later", "History", "Playlists", "Shorts"],
            ["Home", "Explore", "Charts", "Liked Music", "Library", "History"],
        ] {
            #expect(ToolbarTabBarLayout.visibleCount(titles: titles, moreTitle: "More", maxWidth: wide) == titles.count)
            #expect(ToolbarTabBarLayout.visibleCount(titles: titles, moreTitle: "More", maxWidth: narrowest) >= 1)
        }
    }
}
