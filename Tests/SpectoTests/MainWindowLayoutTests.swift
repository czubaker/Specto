import AppKit
import Testing
@testable import Specto

@Suite("Main window layout", .serialized)
struct MainWindowLayoutTests {
    @Test("AI task surfaces use the shared 72-point top inset")
    func aiTaskSurfaceTopPadding() {
        #expect(MainWindowLayout.aiTaskSurfaceTopPadding == 72)
    }

    @Test("Clamps undersized restored content frames")
    func clampsUndersizedContentFrames() {
        let clamped = MainWindowLayout.clampedContentSize(NSSize(width: 500, height: 300))

        #expect(clamped.width == MainWindowLayout.minimumWidth)
        #expect(clamped.height == MainWindowLayout.minimumHeight)
    }

    @Test("The window fits a quarter of a 1440 × 900 MacBook screen")
    func fitsQuarterOfSmallestMacBookScreen() {
        // The menu bar and a Dock at the bottom take about 90 points of the
        // 900; tiling managers leave gaps between the windows. The toolbar
        // adds 52 points above the content.
        let quarter = NSSize(width: 1440 / 2, height: (900 - 90) / 2)
        #expect(MainWindowLayout.minimumWidth <= quarter.width - 16)
        #expect(MainWindowLayout.minimumHeight + 52 <= quarter.height)
    }

    @Test("Leaves larger content frames unchanged")
    func leavesLargerContentFramesUnchanged() {
        let size = NSSize(width: 1400, height: 900)

        #expect(MainWindowLayout.clampedContentSize(size) == size)
    }

    @Test("Minimum AppKit content size matches SwiftUI content floor")
    func minimumContentSizeMatchesSwiftUIFloor() {
        #expect(MainWindowLayout.minimumContentSize.width == MainWindowLayout.minimumWidth)
        #expect(MainWindowLayout.minimumContentSize.height == MainWindowLayout.minimumHeight)
    }

    @Test("Primary window identity follows the SwiftUI scene identifier after navigation changes the title")
    func primaryWindowIdentityUsesSceneIdentifier() {
        #expect(MainWindowLayout.isPrimaryWindowIdentity(
            title: "Home",
            frameAutosaveName: "main",
            identifier: MainWindowLayout.sceneIdentifier
        ))
        #expect(!MainWindowLayout.isPrimaryWindowIdentity(
            title: "Settings",
            frameAutosaveName: "",
            identifier: "settings"
        ))
    }

    @Test("Primary window identity excludes other regular scene windows")
    func primaryWindowIdentityExcludesOtherRegularSceneWindows() {
        #expect(MainWindowLayout.isPrimaryWindowIdentity(title: MainWindowLayout.windowTitle, frameAutosaveName: ""))
        #expect(MainWindowLayout.isPrimaryWindowIdentity(title: "Settings", frameAutosaveName: MainWindowLayout.autosaveName))
        #expect(!MainWindowLayout.isPrimaryWindowIdentity(title: "Settings", frameAutosaveName: ""))
    }

    @Test("Persistent player mounts for authenticated preload or guest playback")
    func persistentPlayerMountingPolicy() {
        #expect(MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: true,
            pendingVideoId: nil,
            isPendingRestoredLoadDeferred: false,
            showVideo: false
        ))
        #expect(MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: false,
            pendingVideoId: "public-video",
            isPendingRestoredLoadDeferred: false,
            showVideo: false
        ))
        #expect(!MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: false,
            pendingVideoId: nil,
            isPendingRestoredLoadDeferred: false,
            showVideo: false
        ))
    }

    @Test("Persistent player defers guest restoration and respects video window ownership", arguments: [true, false])
    func persistentPlayerMountingRespectsPlaybackState(isLoggedIn: Bool) {
        #expect(MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: isLoggedIn,
            pendingVideoId: "restored-video",
            isPendingRestoredLoadDeferred: true,
            showVideo: false
        ) == isLoggedIn)
        #expect(!MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: isLoggedIn,
            pendingVideoId: "playing-video",
            isPendingRestoredLoadDeferred: false,
            showVideo: true
        ))
        #expect(!MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: isLoggedIn,
            pendingVideoId: "restored-video",
            isPendingRestoredLoadDeferred: true,
            showVideo: true
        ))
    }
}
