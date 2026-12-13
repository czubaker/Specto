import Foundation
import Observation

/// Whether the Watch has a session to work with.
///
/// The other apps sign in themselves, with a web view, and their `AuthService` is the state
/// machine around that. The Watch is signed in exactly while it holds a session from the iPhone,
/// so this is the small class the shared API clients find under the same name here.
@MainActor
@Observable
final class AuthService {
    enum State: Equatable {
        case loggedOut
        case loggedIn

        var isLoggedIn: Bool {
            self == .loggedIn
        }
    }

    private(set) var state: State

    /// Changes whenever the session does, so a request that started under the old one is dropped.
    private(set) var accountIdentityGeneration: UInt64 = 0

    /// YouTube refused the session the Watch holds: the iPhone has to send a fresh one.
    private(set) var needsFreshSession = false

    /// The Watch has no guest mode: without a session it only shows what YouTube shows anyone.
    let isGuestModeEnabled = false

    /// Nor a Guest's library: the API clients never answer from one here.
    let usesGuestLibrary = false

    var hasPersonalAccount: Bool {
        self.state.isLoggedIn
    }

    @ObservationIgnored private let store: SessionCookieStore

    init(store: SessionCookieStore = .shared) {
        self.store = store
        self.state = store.session == nil ? .loggedOut : .loggedIn
    }

    /// Takes the session the iPhone sent; nil is its sign-out.
    func adopt(_ session: LinkedSession?) {
        let previous = self.store.session
        guard self.store.replace(with: session) || self.needsFreshSession else { return }
        // The iPhone sends the session again whenever a cookie changes, and Google replaces
        // some every few minutes. The store has the new ones now; only another account, a
        // sign-in or a sign-out is a new identity, which empties every list on the Watch.
        guard self.needsFreshSession || !LinkedSession.isSameSignIn(previous, session) else { return }
        self.accountIdentityGeneration &+= 1
        self.needsFreshSession = false
        self.state = session == nil ? .loggedOut : .loggedIn
    }

    func sessionExpired() {
        self.sessionExpired(ifIdentityGenerationMatches: self.accountIdentityGeneration)
    }

    /// YouTube answered 401 or 403. The cookies stay, in case it was a passing failure, but the
    /// Watch stops using them until the iPhone sends the session again.
    func sessionExpired(ifIdentityGenerationMatches generation: UInt64) {
        guard generation == self.accountIdentityGeneration, self.state.isLoggedIn else { return }
        self.accountIdentityGeneration &+= 1
        self.needsFreshSession = true
        self.state = .loggedOut
    }
}
