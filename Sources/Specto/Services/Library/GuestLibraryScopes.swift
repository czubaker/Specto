import Foundation

// MARK: - GuestLibraryScopes

/// Moves the like-status and favorites caches to and from the Guest's scope
/// when the window crosses the sign-out boundary (ADR-0069), so the Guest's
/// likes never mix with a Google account's.
@MainActor
enum GuestLibraryScopes {
    /// On sign-out: the Guest's likes and favorites take over.
    static func enter(likes: SongLikeStatusManager = .shared, favorites: FavoritesManager = .shared) {
        likes.setActiveAccountID(SongLikeStatusManager.guestAccountID)
        favorites.enterGuestMode()
    }

    /// On sign-in from the Guest. The account's own scopes arrive once its
    /// accounts load; until then ratings use the primary account's cache.
    static func leave(likes: SongLikeStatusManager = .shared, favorites: FavoritesManager = .shared) {
        if likes.activeAccountID == SongLikeStatusManager.guestAccountID {
            likes.setActiveAccountID(nil)
        }
        if favorites.activeScopeID == FavoritesManager.guestScopeID {
            favorites.exitGuestMode()
        }
    }
}
