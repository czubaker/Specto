import Foundation
import Testing
@testable import Specto

/// Signing in from the Guest leaves both of the Guest's scopes, so a Google
/// rating is never cached under the Guest's key (ADR-0069).
@Suite(.tags(.service))
@MainActor
struct GuestLibraryScopesTests {
    @Test("Sign-out enters both Guest scopes and sign-in leaves both")
    func enterAndLeave() {
        let likes = SongLikeStatusManager()
        let favorites = FavoritesManager(skipLoad: true)

        GuestLibraryScopes.enter(likes: likes, favorites: favorites)
        #expect(likes.activeAccountID == SongLikeStatusManager.guestAccountID)
        #expect(favorites.activeScopeID == FavoritesManager.guestScopeID)

        GuestLibraryScopes.leave(likes: likes, favorites: favorites)
        #expect(likes.activeAccountID != SongLikeStatusManager.guestAccountID)
        #expect(favorites.activeScopeID != FavoritesManager.guestScopeID)
    }

    @Test("Leaving keeps an account's scope that is already active")
    func leaveKeepsAccountScope() {
        let likes = SongLikeStatusManager()
        likes.setActiveAccountID("account-mock")

        GuestLibraryScopes.leave(likes: likes, favorites: FavoritesManager(skipLoad: true))

        #expect(likes.activeAccountID == "account-mock")
    }
}
