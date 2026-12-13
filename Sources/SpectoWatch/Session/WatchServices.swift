import Foundation
import Observation

/// The services of the Watch app: the session from the iPhone, and YouTube's API on top of it.
///
/// The API client, its parsers and the view models are the same code the Mac and iPhone apps
/// run. The Watch talks to YouTube directly, so it works with the iPhone out of reach.
@MainActor
@Observable
final class WatchServices {
    let store: SessionCookieStore
    let auth: AuthService
    let youtubeClient: any YouTubeClientProtocol
    let phone: PhoneLink
    let player = WatchPlayer()

    /// Changes with the session, so screens drop what they loaded under the old one.
    private(set) var contentGeneration = 0

    init() {
        let store = SessionCookieStore.shared
        let auth = AuthService(store: store)
        let client = YouTubeClient(authService: auth, webKitManager: store)
        client.brandIdProvider = { [store] in
            store.session?.brandAccountID
        }
        client.accountCacheIdentityProvider = { [store] in
            store.session.map { $0.brandAccountID ?? $0.accountName ?? "account" }
        }
        YouTubeVideoActions.shared.client = client

        self.store = store
        self.auth = auth
        self.youtubeClient = client
        self.phone = PhoneLink()
        Self.applyLanguage(of: store.session)

        self.phone.onSession = { [weak self] session in
            self?.adopt(session)
        }
        self.phone.activate()
    }

    /// Takes the session the iPhone sent; nil is its sign-out.
    private func adopt(_ session: LinkedSession?) {
        if session == nil {
            self.player.stop()
        }
        let generation = self.auth.accountIdentityGeneration
        let language = SettingsManager.shared.contentLanguage
        self.auth.adopt(session)
        Self.applyLanguage(of: session)
        // Another account, or another language picked on the iPhone: what is on screen is
        // loaded again. New cookies for the same sign-in change nothing here.
        guard generation != self.auth.accountIdentityGeneration || language != SettingsManager.shared.contentLanguage else {
            return
        }
        self.youtubeClient.resetSessionStateForAccountSwitch()
        self.contentGeneration += 1
    }

    /// The Watch shows YouTube in the language picked on the iPhone.
    private static func applyLanguage(of session: LinkedSession?) {
        guard let rawValue = session?.contentLanguage else { return }
        let language = SettingsManager.ContentLanguage.stored(rawValue: rawValue)
        if SettingsManager.shared.contentLanguage != language {
            SettingsManager.shared.contentLanguage = language
        }
    }
}
