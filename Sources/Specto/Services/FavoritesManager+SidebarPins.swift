import Foundation

// MARK: - Sidebar Pins Migration

extension FavoritesManager {
    /// A playlist or album once pinned to the sidebar, as it was saved.
    private struct LegacySidebarPin: Decodable {
        enum ItemType: Decodable {
            case album(Album)
            case playlist(Playlist)
        }

        let itemType: ItemType

        var favorite: FavoriteItem {
            switch self.itemType {
            case let .album(album): .from(album)
            case let .playlist(playlist): .from(playlist)
            }
        }
    }

    /// Whether the visible favorites belong to a signed-in account (not
    /// Guest Mode) and are saved to disk (not a test instance).
    var isPersistentAccountScope: Bool {
        !self.skipPersistence && self.activeScopeID != nil && self.activeScopeID != Self.guestScopeID
    }

    /// Where the sidebar kept its pins, beside the favorites.
    var legacySidebarPinsURL: URL {
        self.storageDirectory.appendingPathComponent("sidebar-pins.json")
    }

    /// Where the accounts that have taken the pins are listed.
    private var migratedSidebarPinScopesURL: URL {
        self.storageDirectory.appendingPathComponent("sidebar-pins.migrated-scopes.json")
    }

    /// Moves the playlists and albums once pinned to the sidebar, which went
    /// away with it (ADR-0052), into Favorites, where Home shows them, so
    /// nothing a user pinned is lost. The pins were one list every account
    /// showed, so each signed-in account takes them once, when its favorites
    /// are visible: in their order, skipping what is already a favorite.
    /// The old file stays, and a list beside it records the accounts that
    /// have taken the pins. Returns how many favorites it added.
    @discardableResult
    func migrateSidebarPins() -> Int {
        let fileURL = self.legacySidebarPinsURL
        guard self.isPersistentAccountScope, self.canMutate, let scopeID = self.activeScopeID,
              FileManager.default.fileExists(atPath: fileURL.path)
        else {
            return 0
        }
        var migratedScopes = (try? JSONDecoder().decode(
            Set<String>.self,
            from: Data(contentsOf: self.migratedSidebarPinScopesURL)
        )) ?? []
        guard !migratedScopes.contains(scopeID) else { return 0 }

        let pins: [LegacySidebarPin]
        do {
            pins = try JSONDecoder().decode([LegacySidebarPin].self, from: Data(contentsOf: fileURL))
        } catch {
            // Leave an unreadable file where it is rather than lose it.
            DiagnosticsLogger.ui.error("Couldn't read the old sidebar pins: \(error.localizedDescription, privacy: .public)")
            return 0
        }
        let newFavorites = pins.map(\.favorite).filter { !self.isPinned(contentId: $0.contentId) }
        // `add` puts each item first, so add the last pin first.
        for favorite in newFavorites.reversed() {
            self.add(favorite)
        }
        migratedScopes.insert(scopeID)
        do {
            try JSONEncoder().encode(migratedScopes).write(to: self.migratedSidebarPinScopesURL, options: .atomic)
        } catch {
            DiagnosticsLogger.ui.error("Couldn't record the sidebar pins' move: \(error.localizedDescription, privacy: .public)")
        }
        DiagnosticsLogger.ui.info("Moved \(newFavorites.count) sidebar pins into Favorites")
        return newFavorites.count
    }
}
