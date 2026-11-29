import Foundation
import Testing
@testable import Specto

/// Moving the old sidebar's pins into Favorites (ADR-0052).
@Suite(.serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct FavoritesSidebarPinsMigrationTests {
    @Test("Each account's Favorites take the sidebar pins once, in order")
    func sidebarPinsMoveIntoEachAccountsFavorites() throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        // The removed `SidebarPinnedItem`'s saved shape.
        struct OldPin: Encodable {
            enum ItemType: Encodable {
                case album(Album)
                case playlist(Playlist)
            }

            let itemType: ItemType
        }
        let playlist = TestFixtures.makePlaylist(id: "VL-pinned")
        let album = TestFixtures.makeAlbum(id: "MPRE-pinned")
        let pinsURL = directory.appendingPathComponent("sidebar-pins.json")
        try JSONEncoder().encode([OldPin(itemType: .playlist(playlist)), OldPin(itemType: .album(album))]).write(to: pinsURL)

        let diskManager = FavoritesManager(storageDirectory: directory)
        // Signed out: nothing to move them into yet.
        #expect(diskManager.migrateSidebarPins() == 0)

        let owner = FavoritesManager.identityID(for: "owner@example.test")
        diskManager.setActiveAccountScopeID(FavoritesManager.accountScopeID(ownerID: owner, accountID: "primary"))
        diskManager.add(FavoriteItem.from(TestFixtures.makeSong(id: "already-favorite")))

        #expect(diskManager.migrateSidebarPins() == 2)
        #expect(diskManager.items.map(\.contentId) == ["VL-pinned", "MPRE-pinned", "already-favorite"])
        #expect(diskManager.migrateSidebarPins() == 0)

        // A brand account takes them too, once; the old file stays.
        diskManager.setActiveAccountScopeID(FavoritesManager.accountScopeID(ownerID: owner, accountID: "brand"))
        #expect(diskManager.migrateSidebarPins() == 2)
        #expect(diskManager.items.map(\.contentId) == ["VL-pinned", "MPRE-pinned"])
        #expect(diskManager.migrateSidebarPins() == 0)
        #expect(FileManager.default.fileExists(atPath: pinsURL.path))

        // Removing a pinned favorite later doesn't bring it back.
        diskManager.remove(contentId: "VL-pinned")
        #expect(diskManager.migrateSidebarPins() == 0)
        #expect(!diskManager.isPinned(contentId: "VL-pinned"))
    }

    private static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FavoritesSidebarPinsMigrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
