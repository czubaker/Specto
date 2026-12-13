import Foundation
import Observation

/// The services of the iPhone and iPad app, built once at launch and wired together the way the
/// Mac app wires them in `SpectoApp.init`.
@MainActor
@Observable
final class AppServices {
    let auth: AuthService
    let webKit: WebKitManager
    let musicClient: any YTMusicClientProtocol
    let youtubeClient: any YouTubeClientProtocol
    let account: AccountService
    let player: YouTubePlayerService
    @ObservationIgnored let playbackSession: PlaybackSession
    let watchLink: WatchLink
    /// Kept for as long as the app runs: it watches the player by itself.
    @ObservationIgnored private let watchReporter: SignedOutWatchReporter

    /// Changes when the signed-in identity does, so screens drop what they loaded for the old one.
    private(set) var contentGeneration = 0

    init() {
        let auth = AuthService()
        let webKit = WebKitManager.shared

        let realMusicClient = YTMusicClient(authService: auth, webKitManager: webKit)
        let musicClient: any YTMusicClientProtocol = UITestConfig.isUITestMode ? MockUITestYTMusicClient() : realMusicClient

        let account = AccountService(ytMusicClient: musicClient, authService: auth, webKitManager: webKit)
        realMusicClient.brandIdProvider = { [weak account] in
            account?.currentBrandId
        }
        realMusicClient.accountScopeProvider = { [weak account] in
            account?.currentAccountScopeID
        }

        let realYouTubeClient = YouTubeClient(authService: auth, webKitManager: webKit, askFeatureEnabled: true)
        realYouTubeClient.brandIdProvider = { [weak account] in
            account?.currentBrandId
        }
        realYouTubeClient.accountCacheIdentityProvider = { [weak account] in
            account?.currentAccount?.cacheIdentity
        }
        realYouTubeClient.askAccountBindingProvider = { [weak account] in
            guard let account,
                  let currentAccount = account.currentAccount,
                  currentAccount.isPrimary,
                  account.verifiedAccountId == currentAccount.id,
                  let scopeID = account.currentAccountScopeID
            else {
                return nil
            }
            return YouTubeAskAccountBinding(scopeID: scopeID)
        }
        let youtubeClient: any YouTubeClientProtocol = UITestConfig.isUITestMode ? MockUITestYouTubeClient() : realYouTubeClient

        // Specto's own player where YouTube gives a stream for it, YouTube's web player otherwise.
        let player = YouTubePlayerService(webKitManager: webKit, playbackController: MobilePlaybackController.shared)
        player.youtubeClient = youtubeClient
        NativeVideoPlayer.shared.startsPictureInPictureAutomatically = SettingsManager.shared.automaticPictureInPicture
        #if DEBUG
            // A simulator plays through the Mac's speakers. `-SpectoMuted YES` on launch (or the
            // same key in the app's defaults) keeps a test run silent.
            if UserDefaults.standard.bool(forKey: "SpectoMuted") {
                player.volume = 0
            }
            // `-SpectoVolume 0.01` plays almost silently instead: a muted video doesn't count as
            // sound to iOS, so it can't show whether playback survives the background.
            let testVolume = UserDefaults.standard.double(forKey: "SpectoVolume")
            if testVolume > 0 {
                player.volume = min(testVolume, 1)
            }
        #endif
        YouTubeVideoActions.shared.client = youtubeClient

        // The sleep timer pauses the one player there is, and asks it what plays.
        SleepTimer.shared.pausePlayback = { [weak player] in
            guard let player, player.isPlaying else { return }
            player.pause()
        }
        SleepTimer.shared.nowPlaying = { [weak player] in
            guard let player, let video = player.currentVideo else { return nil }
            return SleepTimer.NowPlaying(
                id: video.videoId,
                progress: player.progress,
                duration: player.duration,
                isPlaying: player.isPlaying,
                isVideo: PlayerPageChoice.shared.page(for: video.videoId) == .video,
                isAd: player.isShowingAd
            )
        }

        self.auth = auth
        self.webKit = webKit
        self.musicClient = musicClient
        self.youtubeClient = youtubeClient
        self.account = account
        self.player = player
        self.playbackSession = PlaybackSession(player: player)
        self.watchLink = WatchLink(webKit: webKit, auth: auth, account: account)
        self.watchReporter = SignedOutWatchReporter(player: player, auth: auth, client: youtubeClient)
    }

    /// The signed-in identity changed: forget cursors and cached pages that belong to the old one.
    func resetForAccountChange() {
        self.musicClient.resetSessionStateForAccountSwitch()
        self.youtubeClient.resetSessionStateForAccountSwitch()
        self.contentGeneration += 1
    }
}
