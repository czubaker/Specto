import Foundation
import Testing
@testable import Kaset

/// Moving the old sidebar's pins into Favorites (ADR-0052).
@Suite(.serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct FavoritesSidebarPinsMigrationTests {
    @Test("Sidebar pins move into Favorites once, in order, keeping a backup")
    func sidebarPinsMoveIntoFavorites() throws {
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
        #expect(FileManager.default.fileExists(atPath: pinsURL.path))

        diskManager.setActiveAccountScopeID(FavoritesManager.accountScopeID(
            ownerID: FavoritesManager.identityID(for: "owner@example.test"),
            accountID: "primary"
        ))
        let song = FavoriteItem.from(TestFixtures.makeSong(id: "already-favorite"))
        diskManager.add(song)

        #expect(diskManager.migrateSidebarPins() == 2)
        #expect(diskManager.items.map(\.contentId) == ["VL-pinned", "MPRE-pinned", "already-favorite"])
        #expect(!FileManager.default.fileExists(atPath: pinsURL.path))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("sidebar-pins.migrated.json").path))
        #expect(diskManager.migrateSidebarPins() == 0)
    }

    private static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FavoritesSidebarPinsMigrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
