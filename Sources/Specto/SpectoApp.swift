// swiftlint:disable file_length
import AppKit
import SwiftUI

// MARK: - SpectoApp

/// Main entry point for the Specto macOS application.
@main
struct SpectoApp: App {
    /// Whether this is Specto's first launch here, for the tour (ADR-0067).
    /// The first stored property, so it reads the preferences before anything
    /// at launch writes them.
    private let isFreshInstall = LaunchHistory.isFreshInstall

    /// App delegate for lifecycle management (background playback).
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.openWindow) private var openWindow

    @State private var authService = AuthService()
    @State private var webKitManager = WebKitManager.shared
    @State private var playerService = PlayerService()
    @State private var youtubePlayerService: YouTubePlayerService
    @State private var playbackArbiter: PlaybackArbiter
    /// Frees the paused player's page while the other one plays (ADR-0074).
    @State private var pausedPlayerUnloader: PausedPlayerUnloader
    /// Tells YouTube what a signed-in viewer watched without the account's cookies: a short
    /// YouTube sent to its Shorts page (ADR-0080, ADR-0084).
    @State private var signedOutWatchReporter: SignedOutWatchReporter
    @State private var sharedClient: any YTMusicClientProtocol
    @State private var sharedYouTubeClient: any YouTubeClientProtocol
    @State private var notificationService: NotificationService?
    @State private var updaterService = UpdaterService()
    @State private var favoritesManager = FavoritesManager.shared
    @State private var likeStatusManager = SongLikeStatusManager.shared
    @State private var accountService: AccountService?
    @State private var profileManager: GoogleProfileManager?
    @State private var scrobblingCoordinator: ScrobblingCoordinator
    @State private var nowPlayingTracklistProvider: NowPlayingTracklistProvider
    @State private var syncedLyricsService: SyncedLyricsService
    @State private var equalizerService = EqualizerService.shared
    @State private var settings = SettingsManager.shared
    @State private var podcastsAvailabilityService = PodcastsAvailabilityService()

    /// Triggers search field focus when set to true.
    @State private var searchFocusTrigger = false

    @State private var textInputFocusState = TextInputFocusState()

    @State private var playbackSpaceKeyMonitor = PlaybackSpaceKeyMonitor()

    @State private var sidebarNavigationReselectGenerations: [NavigationItem: Int] = [:]

    /// Current navigation selection for keyboard navigation.
    @State private var navigationSelection: NavigationItem? = SettingsManager.shared.launchNavigationItem

    /// Current navigation selection for the YouTube (video) experience.
    @State private var youtubeNavigationSelection: YouTubeNavigationItem? = SettingsManager.shared.launchYouTubeNavigationItem

    /// The video's volume before the Playback menu's Mute silenced it.
    @State private var videoVolumeBeforeMute: Double?

    /// Monotonic command request consumed by `MainWindow` to refresh the page on screen.
    @State private var homeRefreshRequestID = 0

    /// Whether the command bar is visible.
    @State private var showCommandBar = false

    /// Whether the "What's New" sheet should be shown.
    @State private var showWhatsNew = false

    /// Incoming app URLs received before auth initialization and guest-startup
    /// cleanup complete. These are replayed only after guest cleanup has run so
    /// cleanup cannot erase URL-started playback.
    @State private var pendingIncomingURLs: [URL] = []

    @State private var didCompleteStartupPlaybackCleanup = false

    init() {
        Bundle.enableAppLocalizationOverride()
        AppTour.prepareAtLaunch()

        let profileStore = GoogleProfileStore.recoveredAtLaunch()
        let auth = AuthService()
        let webkit = WebKitManager.shared
        let player = PlayerService()

        // Use mock client in UI test mode, real client otherwise
        let realClient = YTMusicClient(authService: auth, webKitManager: webkit)
        let client: YTMusicClientProtocol = if UITestConfig.isUITestMode {
            MockUITestYTMusicClient()
        } else {
            realClient
        }

        // Wire up dependencies
        player.setYTMusicClient(client)
        player.setAuthService(auth)
        SongLikeStatusManager.shared.setClient(client)

        // Set shared instance for AppleScript access
        PlayerService.shared = player

        // App Intents (Shortcuts, Siri, Spotlight) reach the same services through a bridge.
        AppIntentsBridge.shared.configureForLaunch(playerService: player, client: client, authService: auth)

        // Create account service
        let account = AccountService(ytMusicClient: client, authService: auth, webKitManager: webkit)
        Self.connectAccountBoundary(auth: auth, account: account)

        // Wire up brand account provider so API requests use the correct account
        realClient.brandIdProvider = { [weak account] in
            account?.currentBrandId
        }
        realClient.accountScopeProvider = { [weak account] in
            account?.currentAccountScopeID
        }

        // YouTube (video) client — same login, www.youtube.com origin
        let realYouTubeClient = YouTubeClient(authService: auth, webKitManager: webkit, askFeatureEnabled: true)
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
        let youtubeClient: YouTubeClientProtocol = if UITestConfig.isUITestMode {
            MockUITestYouTubeClient()
        } else {
            realYouTubeClient
        }

        // YouTube video playback service + the one-audio-source arbiter
        let youtubePlayer = YouTubePlayerService(webKitManager: webkit)
        youtubePlayer.youtubeClient = youtubeClient
        let arbiter = PlaybackArbiter(playerService: player, youtubePlayerService: youtubePlayer)

        _authService = State(initialValue: auth)
        _webKitManager = State(initialValue: webkit)
        _playerService = State(initialValue: player)
        _youtubePlayerService = State(initialValue: youtubePlayer)
        _playbackArbiter = State(initialValue: arbiter)
        _pausedPlayerUnloader = State(initialValue: PausedPlayerUnloader(
            music: MusicPlayerPage(playerService: player),
            video: youtubePlayer
        ))
        _signedOutWatchReporter = State(initialValue: SignedOutWatchReporter(
            player: youtubePlayer,
            auth: auth,
            client: youtubeClient
        ))
        _sharedClient = State(initialValue: client)
        _sharedYouTubeClient = State(initialValue: youtubeClient)
        _syncedLyricsService = State(initialValue: SyncedLyricsService(providers: [
            YTMusicSyncedProvider(client: client),
            LRCLibProvider(),
        ]))
        _notificationService = State(initialValue: NotificationService(playerService: player))
        _accountService = State(initialValue: account)
        _profileManager = State(initialValue: Self.makeProfileManager(store: profileStore, auth: auth, account: account, webKit: webkit))

        // Playback-UI tracklist provider: owns seek-bar segmentation for the current item and is
        // driven by the player, so segments show even without Last.fm connected. Scrobbling keeps
        // its provisional classification state but shares the same cached/coalescing parser.
        let mixTracklistParser = MixTracklistParser(youTubeClient: youtubeClient)
        let tracklistProvider = NowPlayingTracklistProvider(parser: mixTracklistParser)
        player.setNowPlayingTracklistProvider(tracklistProvider)
        _nowPlayingTracklistProvider = State(initialValue: tracklistProvider)

        // Create the scrobbling coordinator with the shared parser. Its classification lifecycle is
        // intentionally independent from the current-item UI provider.
        let lastFMService = LastFMService(credentialStore: ScrobblingCredentialStore())
        let scrobblingCoordinator = ScrobblingCoordinator(
            playerService: player,
            services: [lastFMService],
            mixTracklistParser: mixTracklistParser
        )
        scrobblingCoordinator.restoreAuthState()
        scrobblingCoordinator.startMonitoring()
        ScrobblingCredentialStore.migrateLegacyKeychainItems(thenRestore: scrobblingCoordinator.restoreAuthState)
        _scrobblingCoordinator = State(initialValue: scrobblingCoordinator)

        // Wire up PlayerService to AppDelegate immediately (not in onAppear)
        // This ensures playerService is available for lifecycle events like queue restoration
        self.appDelegate.playerService = player
        self.appDelegate.scrobblingCoordinator = scrobblingCoordinator

        self.appDelegate.startGuestLibrary(playerService: player, youtubePlayerService: youtubePlayer, authService: auth)

        if UITestConfig.isUITestMode {
            DiagnosticsLogger.ui.info("App launched in UI Test mode")
        }
    }

    /// Has sign-in and account switches in both services wait on library mutations.
    private static func connectAccountBoundary(auth: AuthService, account: AccountService) {
        let beginAccountBoundary: @MainActor @Sendable () -> Void = {
            LibraryMutationActions.beginAccountBoundary()
        }
        let endAccountBoundary: @MainActor @Sendable () -> Void = {
            LibraryMutationActions.endAccountBoundary()
        }
        let drainAccountBoundary: @MainActor @Sendable () async -> Void = {
            await LibraryMutationActions.awaitAccountBoundaryDrain()
        }
        auth.setAccountBoundaryHandlers(
            willBegin: beginAccountBoundary,
            didEnd: endAccountBoundary,
            drain: drainAccountBoundary
        )
        account.setAccountBoundaryHandlers(
            willBegin: beginAccountBoundary,
            didEnd: endAccountBoundary,
            drain: drainAccountBoundary
        )
    }

    /// The Google accounts saved on this Mac follow the signed-in session's
    /// accounts list (ADR-0070).
    private static func makeProfileManager(
        store: GoogleProfileStore,
        auth: AuthService,
        account: AccountService,
        webKit: WebKitManager
    ) -> GoogleProfileManager {
        let manager = GoogleProfileManager(store: store, authService: auth, accountService: account, webKitManager: webKit)
        account.signedInAccountDidLoad = { [weak manager] response in
            manager?.signedInAccountDidLoad(response)
        }
        return manager
    }

    var body: some Scene {
        Window("Specto", id: MainWindowLayout.sceneIdentifier) {
            // Skip UI during unit tests to prevent window spam
            if UITestConfig.isRunningUnitTests, !UITestConfig.isUITestMode {
                Color.clear
                    .frame(width: 1, height: 1)
            } else {
                let startupState = self.authService.startupState
                MainWindow(
                    navigationSelection: self.$navigationSelection,
                    youtubeNavigationSelection: self.$youtubeNavigationSelection,
                    homeRefreshRequestID: self.$homeRefreshRequestID,
                    didCompleteStartupPlaybackCleanup: self.$didCompleteStartupPlaybackCleanup,
                    client: self.sharedClient,
                    youtubeClient: self.sharedYouTubeClient
                )
                .id(self.settings.contentLanguage)
                // Only a picked accent overrides the system one on standard controls.
                .tint(self.settings.isUsingCustomAccent ? self.settings.accentColor : nil)
                .environment(\.locale, self.settings.contentLanguage.locale)
                .environment(self.authService)
                .environment(self.webKitManager)
                .environment(self.playerService)
                .environment(self.youtubePlayerService)
                .environment(self.favoritesManager)
                .environment(self.likeStatusManager)
                .environment(self.accountService)
                .environment(self.profileManager)
                .environment(self.scrobblingCoordinator)
                .environment(self.nowPlayingTracklistProvider)
                .environment(self.syncedLyricsService)
                .environment(self.equalizerService)
                .environment(self.podcastsAvailabilityService)
                .environment(\.searchFocusTrigger, self.$searchFocusTrigger)
                .environment(\.sidebarNavigationReselectGenerations, self.$sidebarNavigationReselectGenerations)
                .environment(\.navigationSelection, self.$navigationSelection)
                .environment(\.showCommandBar, self.$showCommandBar)
                .environment(\.showWhatsNew, self.$showWhatsNew)
                .environment(\.usesLegacyMacOS15UI, self.settings.useLegacyMacOS15UI)
                .background {
                    MainWindowRegistrationView(
                        register: { [weak appDelegate = self.appDelegate] window in
                            appDelegate?.registerMainWindow(window)
                        },
                        unregister: { [weak appDelegate = self.appDelegate] window in
                            appDelegate?.unregisterMainWindow(window)
                        }
                    )
                }
                .onAppear {
                    DiagnosticsLogger.app.info("SpectoApp: App content appeared")
                    self.textInputFocusState.startMonitoring()
                    self.playbackSpaceKeyMonitor.start(
                        isPlaybackCommandEnabled: { !self.shouldDisablePlaybackCommand },
                        onPlayPause: { self.performPlayPause() }
                    )
                    // Wire up PlayerService to AppDelegate for dock menu and AppleScript actions
                    // This runs synchronously so AppleScript commands can access playerService immediately
                    self.appDelegate.playerService = self.playerService
                    // Drain any cold-launch URLs once `onReceive` below is subscribed.
                    self.appDelegate.beginOpenURLDelivery()
                    AppIntentsBridge.shared.setShowMainWindowHandler { self.showMainWindow() }
                    PlayerBarCustomization.shared.showMainWindow = { self.showMainWindow() }
                    // Reference notificationService to keep SwiftUI from deallocating it
                    _ = self.notificationService
                }
                .onReceive(NotificationCenter.default.publisher(for: .spectoOpenURLs)) { notification in
                    guard let urls = notification.object as? [URL] else { return }
                    for url in urls {
                        self.handleIncomingURL(url)
                    }
                }
                .task(id: startupState) {
                    guard let startupState else { return }
                    DiagnosticsLogger.app.info("SpectoApp: Root task started")
                    let signOutSequence = self.authService.signOutSequence
                    // Check if user is already logged in from previous session
                    guard await self.authService.checkLoginStatusForStartup(
                        expectedState: startupState
                    ), !Task.isCancelled,
                    self.authService.startupState == startupState,
                    self.authService.signOutSequence == signOutSequence
                    else { return }
                    DiagnosticsLogger.app.info("SpectoApp: Login status check complete")
                    if !self.didCompleteStartupPlaybackCleanup {
                        if self.authService.signOutSequence > 0 {
                            self.playerService.clearPlaybackForSignOut()
                            self.youtubePlayerService.stop()
                        } else if self.authService.state.isLoggedIn {
                            self.playerService.clearGuestPlaybackForAuthenticatedStartup()
                        } else {
                            self.playerService.clearPlaybackForGuestStartup()
                            self.youtubePlayerService.stop()
                        }
                        self.didCompleteStartupPlaybackCleanup = true
                        AppIntentsBridge.shared.markStartupComplete()
                    }
                    self.drainPendingIncomingURLsIfReady()

                    // This task owns account loading for startup, login, and recovery.
                    self.accountService?.authenticationIdentityDidChange()
                    await self.accountService?.fetchAccounts()

                    // Warm up Foundation Models in background (macOS 26+ only)
                    if !self.settings.useLegacyMacOS15UI, #available(macOS 26.0, *),
                       !FoundationModelsService.shared.isWarmedUp
                    {
                        await FoundationModelsService.shared.warmup()
                    }
                }
                // Claim deep links for this existing window so macOS does not
                // spawn/tear down a second scene around `specto://`.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onChange(of: self.playerService.isPlaying) { _, isPlaying in
                    // The Core Audio process tap needs WebKit's GPU
                    // process to be actively emitting audio before it
                    // can be discovered. When playback starts, give the
                    // equalizer a chance to spin up.
                    if isPlaying {
                        self.equalizerService.retryStartIfEnabled()
                        // One audio source at a time: music starting pauses video.
                        self.playbackArbiter.musicDidStartPlaying()
                    }
                    self.pausedPlayerUnloader.evaluate()
                }
                .onChange(of: self.youtubePlayerService.isPlaying) { _, _ in
                    self.pausedPlayerUnloader.evaluate()
                }
                .onChange(of: self.youtubePlayerService.surfaceLocation) { _, location in
                    self.handleYouTubeSurfaceLocationChange(location)
                    self.pausedPlayerUnloader.evaluate()
                }
                .onChange(of: self.youtubePlayerService.popInRequest) { _, request in
                    // Pop-in from the floating window: bring the app to the
                    // video source; YouTubeContentView opens/adopts the
                    // watch view and consumes the request.
                    guard request != nil else { return }
                    self.settings.appSource = .video
                    self.showMainWindow()
                }
                .task {
                    NowPlayingManager.shared.configureYouTubeRouting(
                        youtubePlayerService: self.youtubePlayerService,
                        arbiter: self.playbackArbiter
                    )
                    DiscordRichPresenceService.shared.configure(
                        playerService: self.playerService,
                        youtubePlayerService: self.youtubePlayerService
                    )
                    self.configureSleepTimer()
                }
                .onChange(of: self.settings.discordRichPresenceEnabled) { _, _ in
                    DiscordRichPresenceService.shared.refreshEnablement()
                }
                .onChange(of: self.playerService.isMiniPlayerVisible) { _, isVisible in
                    self.handleMiniPlayerVisibilityChange(isVisible)
                }
                .onChange(of: self.playerService.miniPlayerPanel) { _, _ in
                    MiniPlayerWindowController.shared.syncWindowState()
                }
                .onChange(of: self.settings.keepMiniPlayerOnTop) { _, _ in
                    MiniPlayerWindowController.shared.syncWindowState()
                }
                .onChange(of: self.settings.keepYouTubeVideoOnTop) { _, _ in
                    YouTubeVideoWindowController.shared.syncWindowState()
                }
            }
        }
        .defaultSize(width: MainWindowLayout.defaultWidth, height: MainWindowLayout.defaultHeight)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: ["*"])

        Settings {
            SettingsView()
                .id(self.settings.contentLanguage)
                // Only a picked accent overrides the system one on standard controls.
                .tint(self.settings.isUsingCustomAccent ? self.settings.accentColor : nil)
                .environment(\.locale, self.settings.contentLanguage.locale)
                .environment(self.authService)
                .environment(self.accountService)
                // Sign Out in Settings hands over to the next saved account.
                .environment(self.profileManager)
                .environment(self.updaterService)
                .environment(self.scrobblingCoordinator)
                .environment(self.equalizerService)
        }
        // The main window's toolbar, not a Settings window's default
        // preferences toolbar: that one is sized for icons over labels and
        // leaves the tab capsule in a tall band.
        .windowToolbarStyle(.unified)
        .commands {
            PlayerBarCustomizationCommands()
            YouTubeGridZoomCommands(
                isGridOnScreen: YouTubeGridZoom.isGridOnScreen(selection: self.youtubeNavigationSelection),
                zoom: self.settings.youtubeGridZoom
            )
            // Check for Updates command in app menu
            CommandGroup(after: .appInfo) {
                Button(String(localized: "Check for Updates...")) {
                    self.updaterService.checkForUpdates()
                }
                .disabled(!self.updaterService.canCheckForUpdates)
            }

            // Playback commands — routed to whichever player is active
            // (the YouTube video player when it played last, music otherwise).
            CommandMenu("Playback") {
                // Play/Pause - Space
                Button(self.activePlayerIsPlaying ? String(localized: "Pause") : String(localized: "Play")) {
                    self.performPlayPause()
                }
                .keyboardShortcut(self.playbackShortcut(.space, modifiers: []))
                .disabled(self.shouldDisablePlaybackCommand)

                Divider()

                // Next Track - ⌘→
                Button(String(localized: "Next")) {
                    if self.playbackArbiter.routesMediaKeysToVideo {
                        Task {
                            await self.youtubePlayerService.skipForward()
                        }
                    } else {
                        Task {
                            await self.playerService.next()
                        }
                    }
                }
                .keyboardShortcut(self.playbackShortcut(.rightArrow, modifiers: .command))
                .disabled(self.shouldDisableTrackNavigationCommands)

                // Previous Track - ⌘←
                Button(String(localized: "Previous")) {
                    if self.playbackArbiter.routesMediaKeysToVideo {
                        self.youtubePlayerService.skipBackward()
                    } else {
                        Task {
                            await self.playerService.previous()
                        }
                    }
                }
                .keyboardShortcut(self.playbackShortcut(.leftArrow, modifiers: .command))
                .disabled(self.shouldDisableTrackNavigationCommands)

                Divider()

                // Volume Up - ⌘↑. Like Play/Pause, Next and Previous, the volume
                // commands go to the video while a video is what plays.
                Button(String(localized: "Volume Up")) {
                    self.changeVolume(by: 0.1)
                }
                .keyboardShortcut(self.playbackShortcut(.upArrow, modifiers: .command))

                // Volume Down - ⌘↓
                Button(String(localized: "Volume Down")) {
                    self.changeVolume(by: -0.1)
                }
                .keyboardShortcut(self.playbackShortcut(.downArrow, modifiers: .command))

                // Mute
                Button(self.activePlayerIsMuted ? String(localized: "Unmute") : String(localized: "Mute")) {
                    if self.playbackArbiter.routesMediaKeysToVideo {
                        self.toggleVideoMute()
                    } else {
                        Task {
                            await self.playerService.toggleMute()
                        }
                    }
                }

                Divider()

                // Shuffle - ⌘S
                Button(self.playerService.shuffleEnabled ? String(localized: "Shuffle Off") : String(localized: "Shuffle On")) {
                    self.playerService.toggleShuffle()
                }
                .keyboardShortcut("s", modifiers: .command)

                // Repeat - ⌘R in YouTube Music; YouTube's ⌘R reloads the page.
                Button(self.repeatModeLabel) {
                    self.playerService.cycleRepeatMode()
                }
                .keyboardShortcut(self.settings.appSource == .video ? nil : KeyboardShortcut("r", modifiers: .command))

                Divider()

                // Lyrics - ⌘L
                Button(self.playerService.showLyrics ? String(localized: "Hide Lyrics") : String(localized: "Show Lyrics")) {
                    guard self.settings.appSource == .music else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        self.playerService.showLyrics.toggle()
                    }
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(self.settings.appSource != .music)

                Divider()

                Menu(String(localized: "Sleep Timer")) {
                    SleepTimerMenuContent()
                }
            }

            // Navigation commands, where the sidebar toggle was. Each routes
            // to the active source's equivalent tab.
            CommandGroup(replacing: .sidebar) {
                // Back - ⌘[, Forward - ⌘], as in Safari and Finder
                Button(String(localized: "Back")) {
                    NavigationHistory.shared.goBack()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!NavigationHistory.shared.canGoBack)

                Button(String(localized: "Forward")) {
                    NavigationHistory.shared.goForward()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!NavigationHistory.shared.canGoForward)

                // Refresh - ⌘R in YouTube, as a browser reloads, where it
                // isn't Repeat; ⇧⌘R in both (MainWindow keeps it in YouTube).
                Button(String(localized: "Refresh")) {
                    self.homeRefreshRequestID += 1
                }
                .keyboardShortcut("r", modifiers: self.settings.appSource == .video ? .command : [.command, .shift])
                .disabled(!self.canRefreshPage)

                Divider()

                // Home - ⌘1
                Button(String(localized: "Home")) {
                    if self.settings.appSource == .video {
                        self.youtubeNavigationSelection = .home
                    } else {
                        self.navigationSelection = .home
                    }
                }
                .keyboardShortcut("1", modifiers: .command)

                // Explore - ⌘2
                Button(String(localized: "Explore")) {
                    if self.settings.appSource == .video {
                        self.youtubeNavigationSelection = .explore
                    } else {
                        self.navigationSelection = .explore
                    }
                }
                .keyboardShortcut("2", modifiers: .command)

                // Library - ⌘3
                Button(String(localized: "Library")) {
                    if self.settings.appSource == .video {
                        self.youtubeNavigationSelection = .playlists
                    } else {
                        self.navigationSelection = .library
                    }
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                // Switch Source - ⌘⇧Y
                Button(AppSourceSwitch.title(switchingTo: self.settings.appSource == .music ? .video : .music)) {
                    AppSourceSwitch.toggle(youtubePlayer: self.youtubePlayerService)
                }
                .keyboardShortcut("y", modifiers: [.command, .shift])
                .disabled(self.settings.appMode != .both)

                Divider()

                // Search - ⌘F
                Button(String(localized: "Search")) {
                    if self.settings.appSource == .video {
                        // On Search already: back to its field from a page opened
                        // from the results, as in YouTube Music.
                        if self.youtubeNavigationSelection == .search {
                            YouTubePageRefresh.shared.store?.navigationPath = []
                        }
                        self.youtubeNavigationSelection = .search
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(100))
                            self.searchFocusTrigger = true
                        }
                        return
                    }
                    self.activateMusicSearch()
                }
                .keyboardShortcut("f", modifiers: .command)

                // Command Bar - ⌘K
                if PlatformCapabilities.supportsCommandBar(usesLegacyMacOS15UI: self.settings.useLegacyMacOS15UI) {
                    Button(String(localized: "Command Bar")) {
                        self.showCommandBar = true
                    }
                    .keyboardShortcut("k", modifiers: .command)
                    // It answers about YouTube Music, for an account: the main
                    // window opens it nowhere else (`supportsCommandBarUI`).
                    .disabled(self.settings.appSource != .music || !self.authService.hasPersonalAccount)
                }

                Divider()

                SystemPictureInPictureButton(player: self.youtubePlayerService)

                Toggle(String(localized: "Float on Top"), isOn: self.$settings.keepYouTubeVideoOnTop)
                    .disabled(!YouTubeVideoWindowLevelPolicy.canToggleFloatOnTop(
                        isFloating: self.youtubePlayerService.surfaceLocation == .floating,
                        isFullscreenOrTransitioning: self.youtubePlayerService.isWindowFullscreen
                    ))

                Divider()

                Picker(String(localized: "Appearance"), selection: self.$settings.appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu)
            }

            // Window menu - show main window
            CommandGroup(after: .windowArrangement) {
                Button(String(localized: "Switch to Mini Player")) {
                    if self.playerService.isMiniPlayerVisible,
                       self.playerService.miniPlayerMode == .switchFromMainWindow
                    {
                        _ = self.playerService.closeMiniPlayer()
                    } else {
                        self.playerService.openMiniPlayer(mode: .switchFromMainWindow)
                    }
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Divider()

                Button(String(localized: "Specto")) {
                    self.showMainWindow()
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            // Help menu - What's New
            CommandGroup(after: .appInfo) {
                Divider()
                Button(String(localized: "What's New in Specto")) {
                    self.showWhatsNew = true
                }
            }

            // The tour the first launch shows (ADR-0067).
            CommandGroup(after: .help) {
                Button(String(localized: "Specto Tour")) {
                    self.showMainWindow()
                    AppTour.shared.restart()
                }
            }
        }
    }

    private func handleYouTubeSurfaceLocationChange(_ location: YouTubePlayerService.SurfaceLocation) {
        // The floating window hosts the video surface whenever it is popped out
        // (or the inline watch view went away).
        if location == .floating {
            YouTubeVideoWindowController.shared.show(youtubePlayerService: self.youtubePlayerService, authService: self.authService)
        } else {
            YouTubeVideoWindowController.shared.close()
        }
    }

    private func handleMiniPlayerVisibilityChange(_ isVisible: Bool) {
        if isVisible {
            MiniPlayerWindowController.shared.show(
                playerService: self.playerService,
                client: self.sharedClient,
                syncedLyricsService: self.syncedLyricsService,
                authService: self.authService
            )
            if self.playerService.miniPlayerMode == .switchFromMainWindow {
                Task { @MainActor in
                    // Let the AppKit mini-player window order front before hiding
                    // the main SwiftUI scene. Otherwise AppKit can see a transient
                    // no-visible-window state and terminate the app.
                    try? await Task.sleep(for: .milliseconds(100))
                    guard self.playerService.isMiniPlayerVisible,
                          self.playerService.miniPlayerMode == .switchFromMainWindow
                    else { return }
                    self.hideMainWindow()
                }
            }
        } else {
            MiniPlayerWindowController.shared.close()
            if self.playerService.consumeMiniPlayerMainWindowRestoreRequest() {
                self.showMainWindow()
            }
        }
    }

    private func activateMusicSearch() {
        let alreadyOnSearch = self.navigationSelection == .search
        self.navigationSelection = .search
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            if alreadyOnSearch {
                self.sidebarNavigationReselectGenerations[.search, default: 0] += 1
            }
            self.searchFocusTrigger = true
        }
    }

    /// Shows the main window.
    private func showMainWindow() {
        guard !self.focusExistingMainWindow() else { return }

        self.openWindow(id: MainWindowLayout.sceneIdentifier)
        NSApplication.shared.activate(ignoringOtherApps: true)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            _ = self.focusExistingMainWindow()
        }
    }

    @discardableResult
    private func focusExistingMainWindow() -> Bool {
        // Find and show the main window
        for window in NSApplication.shared.windows where window.frameAutosaveName == MainWindowLayout.autosaveName {
            MainWindowLayout.configure(window)
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return true
        }

        for window in NSApplication.shared.windows where window.title == MainWindowLayout.windowTitle && !Self.isAuxiliaryPlayerWindow(window) {
            MainWindowLayout.configure(window)
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return true
        }

        // Fallback: find any main-capable window that's not an auxiliary player window.
        // Do not apply the primary-window sizing contract here: a generic fallback
        // may match Settings or another regular scene window.
        for window in NSApplication.shared.windows where window.canBecomeMain {
            if Self.isAuxiliaryPlayerWindow(window) {
                continue
            }
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return true
        }

        return false
    }

    private static func isAuxiliaryPlayerWindow(_ window: NSWindow) -> Bool {
        AccessibilityID.isAuxiliaryPlayerWindowIdentifier(window.identifier?.rawValue)
    }

    /// Hides the main window while keeping playback and auxiliary windows alive.
    private func hideMainWindow() {
        for window in NSApplication.shared.windows where window.frameAutosaveName == MainWindowLayout.autosaveName {
            window.orderOut(nil)
            return
        }

        for window in NSApplication.shared.windows where window.canBecomeMain {
            if Self.isAuxiliaryPlayerWindow(window) {
                continue
            }
            window.orderOut(nil)
            return
        }
    }

    /// Lets the sleep timer see and pause both players: it ends what plays,
    /// video or music.
    private func configureSleepTimer() {
        let playerService = self.playerService
        let youtubePlayerService = self.youtubePlayerService
        let arbiter = self.playbackArbiter
        SleepTimer.shared.pausePlayback = {
            if youtubePlayerService.isPlaying {
                youtubePlayerService.pause()
            }
            if playerService.isPlaying {
                Task { await playerService.pause() }
            }
        }
        SleepTimer.shared.nowPlaying = {
            if arbiter.routesMediaKeysToVideo, let video = youtubePlayerService.currentVideo {
                return SleepTimer.NowPlaying(
                    id: video.videoId,
                    progress: youtubePlayerService.progress,
                    duration: youtubePlayerService.duration,
                    isPlaying: youtubePlayerService.isPlaying,
                    isVideo: true,
                    isAd: youtubePlayerService.isShowingAd
                )
            }
            guard let track = playerService.currentTrack else { return nil }
            return SleepTimer.NowPlaying(
                id: track.videoId,
                progress: playerService.progress,
                duration: playerService.duration,
                isPlaying: playerService.isPlaying,
                isVideo: false,
                isAd: playerService.isShowingAd
            )
        }
    }

    /// Plays or pauses the routed player: the Playback menu's Play/Pause and
    /// Space over a track list.
    private func performPlayPause() {
        if self.playbackArbiter.routesMediaKeysToVideo {
            self.youtubePlayerService.playPause()
        } else {
            Task {
                await self.playerService.playPause()
            }
        }
    }

    /// Whether the currently routed player (video or music) is playing.
    private var activePlayerIsPlaying: Bool {
        if self.playbackArbiter.routesMediaKeysToVideo {
            self.youtubePlayerService.isPlaying
        } else {
            self.playerService.isPlaying
        }
    }

    private func playbackShortcut(_ key: KeyEquivalent, modifiers: EventModifiers) -> KeyboardShortcut? {
        guard !self.textInputFocusState.isFocused else { return nil }
        return KeyboardShortcut(key, modifiers: modifiers)
    }

    private var shouldDisablePlaybackCommand: Bool {
        !self.playbackArbiter.routesMediaKeysToVideo
            && self.playerService.currentTrack == nil
            && self.playerService.pendingPlayVideoId == nil
    }

    private var shouldDisableTrackNavigationCommands: Bool {
        !self.playbackArbiter.routesMediaKeysToVideo && self.playerService.currentEpisode != nil
    }

    /// Whether the page on screen has a refresh: each YouTube page does, and
    /// the YouTube Music pages that offer one.
    private var canRefreshPage: Bool {
        switch self.settings.appSource {
        case .music:
            MusicPageRefresh.shared.canRefresh
        case .video:
            self.youtubeNavigationSelection != nil
        }
    }

    /// Label for repeat mode menu item.
    private var repeatModeLabel: String {
        switch self.playerService.repeatMode {
        case .off:
            String(localized: "Repeat All")
        case .all:
            String(localized: "Repeat One")
        case .one:
            String(localized: "Repeat Off")
        }
    }
}

// MARK: - URL Handling

extension SpectoApp {
    /// Handles an incoming URL (from custom scheme).
    private func handleIncomingURL(_ url: URL) {
        DiagnosticsLogger.app.info("Received URL: \(url.absoluteString)")

        guard !self.authService.state.isInitializing, self.didCompleteStartupPlaybackCleanup else {
            DiagnosticsLogger.app.info("Startup auth/guest cleanup still running; deferring incoming URL")
            self.pendingIncomingURLs.append(url)
            return
        }

        self.handleReadyIncomingURL(url)
    }

    private func drainPendingIncomingURLsIfReady() {
        guard !self.authService.state.isInitializing,
              self.didCompleteStartupPlaybackCleanup,
              !self.pendingIncomingURLs.isEmpty
        else { return }

        let urls = self.pendingIncomingURLs
        self.pendingIncomingURLs.removeAll()
        for url in urls {
            self.handleReadyIncomingURL(url)
        }
    }

    private func handleReadyIncomingURL(_ url: URL) {
        guard let content = URLHandler.parse(url) else {
            DiagnosticsLogger.app.warning("Unrecognized URL format: \(url.absoluteString)")
            return
        }

        self.handleParsedContent(content)
    }

    /// Handles parsed URL content: plays a song or video, or opens its page
    /// on the side the app mode shows (ADR-0059).
    private func handleParsedContent(_ content: URLHandler.ParsedContent) {
        self.showMainWindow()

        guard let action = IncomingLinkAction.action(for: content, appMode: self.settings.appMode) else {
            // Only YouTube Only drops links (YouTube Music albums and library
            // artists), and its YouTube pages show the toast. Specto came
            // forward and the browser tab is gone, so say why nothing opened.
            DiagnosticsLogger.app.info("Link has no page on the side this app mode shows")
            YouTubeVideoActions.shared.showToast(
                message: String(localized: "YouTube Music albums and artists don’t open in YouTube Only mode."),
                isError: true
            )
            return
        }

        switch action {
        case let .playSong(videoId):
            DiagnosticsLogger.app.info("Playing song from URL: \(videoId)")
            self.settings.appSource = .music
            let song = Song.placeholder(videoId: videoId)
            // Reserve intent synchronously so a later URL in the same batch
            // invalidates this asynchronous playback before it can start.
            let intent = self.playerService.beginMusicPlaybackIntent()
            Task {
                // Match AppleScript `play video` / other external play entry points.
                await self.playerService.playWithRadio(song: song, intent: intent)
            }

        case let .watchVideo(videoId, startTime):
            DiagnosticsLogger.app.info("Opening YouTube video from URL")
            self.settings.appSource = .video
            let video = YouTubeVideo(videoId: videoId, title: YouTubePlayerService.linkPlaceholderTitle)
            if let startTime {
                // The watch page adopts the playing video instead of starting
                // it again from the top.
                self.youtubePlayerService.play(
                    video: video,
                    usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore,
                    startAt: startTime
                )
            }
            IncomingLinkNavigator.shared.open(.watch(video))

        case let .openMusicPage(page):
            DiagnosticsLogger.app.info("Opening music page from URL")
            self.settings.appSource = .music
            // The page goes under the full-screen player; show it instead.
            self.playerService.showFullScreenPlayer = false
            IncomingLinkNavigator.shared.open(page)

        case let .openYouTubePage(route):
            DiagnosticsLogger.app.info("Opening YouTube page from URL")
            self.settings.appSource = .video
            IncomingLinkNavigator.shared.open(route)
        }
    }
}

// MARK: - SettingsPane

/// A section of the Settings window, a tab in its toolbar.
enum SettingsPane: String, CaseIterable, Identifiable, ToolbarTab {
    case general
    case music
    case youtube
    case equalizer
    case integrations
    case intelligence
    case extensions

    var id: String {
        self.rawValue
    }

    var displayName: String {
        switch self {
        case .general: String(localized: "General")
        case .music: String(localized: "Music")
        case .youtube: String(localized: "YouTube")
        case .equalizer: String(localized: "Equalizer")
        case .integrations: String(localized: "Integrations")
        case .intelligence: String(localized: "Intelligence")
        case .extensions: String(localized: "Extensions")
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .music: AppSource.music.icon
        case .youtube: AppSource.video.icon
        case .equalizer: "slider.vertical.3"
        case .integrations: "point.3.connected.trianglepath.dotted"
        case .intelligence: "sparkles"
        case .extensions: "puzzlepiece.extension"
        }
    }

    /// The panes to show: Music and YouTube follow the app mode, and
    /// Intelligence needs Apple Intelligence (macOS 26, not the legacy UI).
    static func available(appMode: AppMode, hasIntelligence: Bool) -> [SettingsPane] {
        self.allCases.filter { pane in
            switch pane {
            case .music: appMode.showsMusic
            case .youtube: appMode.showsYouTube
            case .intelligence: hasIntelligence
            default: true
            }
        }
    }

    /// The pane on screen: `selection`, or General when it's gone (the app
    /// mode dropped Music or YouTube while it was open).
    static func shown(_ selection: SettingsPane, in panes: [SettingsPane]) -> SettingsPane {
        panes.contains(selection) ? selection : .general
    }
}

// MARK: - SettingsLayout

/// The Settings window's measurements (ADR-0051).
enum SettingsLayout {
    /// Wide enough for the Equalizer's six bands, and no wider, like System
    /// Settings: forms don't stretch into long rows. The height follows the
    /// user.
    static let width: CGFloat = 760

    /// Where the toolbar's items start, past the window buttons; measured on
    /// macOS 26, whose buttons are the largest.
    static let windowButtonsExtent: CGFloat = 96

    /// The least room the tab capsule leaves at the window's trailing edge.
    static let trailingMargin: CGFloat = 8

    /// The width the tab capsule may take. The toolbar centers it while it
    /// clears the window buttons on both sides (568pt), and otherwise starts
    /// it just past them, so it may take the whole width beyond them: the
    /// seven panes fit in every language Specto ships, a little off center
    /// where they need more than 568pt (English, 588pt: 10pt). Panes that
    /// still don't fit go into More, as the main window's tabs do.
    static var tabBarMaxWidth: CGFloat {
        self.width - self.windowButtonsExtent - self.trailingMargin
    }
}

// MARK: - SettingsView

/// The Settings window: its panes as tabs in the toolbar, in the same capsule
/// as the main window's sections, with the selected one below.
struct SettingsView: View {
    @Environment(ScrobblingCoordinator.self) private var scrobblingCoordinator
    @State private var settings = SettingsManager.shared
    @State private var selection: SettingsPane

    init(selection: SettingsPane = .general) {
        self._selection = State(initialValue: selection)
    }

    private var panes: [SettingsPane] {
        var hasIntelligence = false
        if !self.settings.useLegacyMacOS15UI, #available(macOS 26.0, *) {
            hasIntelligence = true
        }
        return SettingsPane.available(appMode: self.settings.appMode, hasIntelligence: hasIntelligence)
    }

    var body: some View {
        let panes = self.panes
        let shownPane = SettingsPane.shown(self.selection, in: panes)
        self.detail(for: shownPane)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Names the window in the Window menu; on screen, the selected
            // tab names the pane.
            .navigationTitle(shownPane.displayName)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    ToolbarTabBar(
                        tabs: panes,
                        selection: shownPane,
                        maxWidth: SettingsLayout.tabBarMaxWidth,
                        accessibilityIdentifier: AccessibilityID.Settings.tab(for:),
                        select: { self.selection = $0 }
                    )
                    .accessibilityIdentifier(AccessibilityID.Settings.tabBar)
                }
            }
            .toolbar(removing: .title)
            .background(SettingsWindowToolbarStyle().frame(width: 0, height: 0).accessibilityHidden(true))
            .frame(width: SettingsLayout.width)
            .frame(minHeight: 480, idealHeight: 560)
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        switch pane {
        case .general:
            GeneralSettingsPane()
        case .music:
            MusicSettingsView()
        case .youtube:
            YouTubeSettingsView()
        case .equalizer:
            EqualizerSettingsView()
        case .integrations:
            // Scrobbling services and Discord: what Specto shares with other apps.
            ScrobblingSettingsView()
                .environment(self.scrobblingCoordinator)
        case .intelligence:
            if #available(macOS 26.0, *) {
                IntelligenceSettingsView()
            }
        case .extensions:
            ExtensionsSettingsView()
        }
    }
}

// MARK: - GeneralSettingsPane

/// General, which reads the updater only while it is on screen.
private struct GeneralSettingsPane: View {
    @Environment(UpdaterService.self) private var updaterService

    var body: some View {
        GeneralSettingsView(updaterService: self.updaterService)
    }
}

// MARK: - AccessibilityID.Settings

extension AccessibilityID {
    enum Settings {
        static let tabBar = "settings.tabs"

        static func tab(for pane: SettingsPane) -> String {
            "settings.\(pane.rawValue)"
        }
    }
}

// MARK: - Video Volume Commands

extension SpectoApp {
    /// Whether the player the volume commands go to is silent.
    private var activePlayerIsMuted: Bool {
        self.playbackArbiter.routesMediaKeysToVideo ? self.youtubePlayerService.volume == 0 : self.playerService.isMuted
    }

    /// Volume Up and Volume Down: the video's volume while a video is what plays, else
    /// YouTube Music's.
    private func changeVolume(by step: Double) {
        guard self.playbackArbiter.routesMediaKeysToVideo else {
            Task {
                await self.playerService.setVolume(min(1.0, max(0.0, self.playerService.volume + step)))
            }
            return
        }
        self.changeVideoVolume(by: step)
    }

    private func changeVideoVolume(by step: Double) {
        let level = VideoVolumeCommand.level(self.youtubePlayerService.volume, changedBy: step)
        if level > 0 {
            self.videoVolumeBeforeMute = nil
        }
        self.youtubePlayerService.volume = level
    }

    /// Mute for the video: silent, and back to the level it had. The video player has no mute
    /// of its own; its bar's slider at zero reads as muted here too.
    private func toggleVideoMute() {
        let player = self.youtubePlayerService
        if player.volume > 0 {
            self.videoVolumeBeforeMute = player.volume
            player.volume = 0
        } else {
            player.volume = VideoVolumeCommand.levelAfterUnmute(before: self.videoVolumeBeforeMute)
            self.videoVolumeBeforeMute = nil
        }
    }
}
