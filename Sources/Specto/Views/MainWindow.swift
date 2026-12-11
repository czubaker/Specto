// swiftlint:disable file_length

import SwiftUI

// MARK: - MainWindow

/// Main application window: the active section fills it, with its tabs and
/// controls in the toolbar (no sidebar, ADR-0052) and the player bar below.
struct MainWindow: View { // swiftlint:disable:this type_body_length
    private static let accountResolutionGateTimeout: Duration = .seconds(2)

    private struct PresentedWhatsNew: Identifiable {
        let whatsNew: WhatsNew
        let requestedVersion: WhatsNew.Version

        var id: String {
            "\(self.requestedVersion.description)::\(self.whatsNew.version.description)"
        }
    }

    private struct PodcastsProbeTaskID: Hashable {
        let authGeneration: UInt64
        let accountID: String
    }

    /// The section Search covered, and its path, to go back to with a second
    /// click of the Search button.
    private struct SearchReturn<Section, Path> {
        let section: Section
        let path: Path?
    }

    /// - Parameter holdsPlaybackPageUnloaded: The paused track's page was
    ///   freed while a video played (ADR-0074) and waits for play.
    nonisolated static func shouldMountPersistentPlayer(
        isLoggedIn: Bool,
        pendingVideoId: String?,
        isPendingRestoredLoadDeferred: Bool,
        showVideo: Bool,
        holdsPlaybackPageUnloaded: Bool = false
    ) -> Bool {
        !showVideo && !holdsPlaybackPageUnloaded
            && (isLoggedIn || (!isPendingRestoredLoadDeferred && pendingVideoId != nil))
    }

    @Environment(AuthService.self) private var authService
    @Environment(PlayerService.self) private var playerService
    @Environment(YouTubePlayerService.self) private var youtubePlayerService
    @Environment(WebKitManager.self) private var webKitManager
    @Environment(AccountService.self) private var accountService
    @Environment(GoogleProfileManager.self) private var profileManager
    @Environment(SongLikeStatusManager.self) private var likeStatusManager
    @Environment(PodcastsAvailabilityService.self) private var podcastsAvailability
    @Environment(\.searchFocusTrigger) private var searchFocusTrigger
    @Environment(\.sidebarNavigationReselectGenerations) private var sidebarNavigationReselectGenerations
    @Environment(\.showCommandBar) private var showCommandBar
    @Environment(\.showWhatsNew) private var showWhatsNew
    @Environment(\.usesLegacyMacOS15UI) private var usesLegacyMacOS15UI
    @Environment(\.openSettings) private var openSettings

    /// Binding to navigation selection for keyboard shortcut control from parent.
    @Binding var navigationSelection: NavigationItem?

    /// Binding to the YouTube (video) experience's navigation selection.
    @Binding var youtubeNavigationSelection: YouTubeNavigationItem?

    /// Monotonic request from View → Refresh: the page on screen.
    @Binding var homeRefreshRequestID: Int

    /// Whether startup guest playback cleanup has completed.
    @Binding var didCompleteStartupPlaybackCleanup: Bool

    /// Shared API client used by all views and services.
    let client: any YTMusicClientProtocol

    /// Shared YouTube (video) API client.
    let youtubeClient: any YouTubeClientProtocol

    /// App-wide settings; drives the active content source (music vs. video).
    @State private var settings = SettingsManager.shared

    /// View models for the YouTube experience (persist across source toggles).
    @State private var youtubeStore: YouTubeViewModelStore

    /// YouTube pages that links open (ADR-0059).
    @State private var incomingLinks = IncomingLinkNavigator.shared

    @State private var showLoginSheet = false
    @State private var showAddAccountSheet = false
    @State private var showMoveLibrarySheet = false
    @State private var profileSwitchFailurePresented = false
    @State private var playerBarCustomization = PlayerBarCustomization.shared
    @State private var isCommandBarPresented = false
    @State private var whatsNewToPresent: PresentedWhatsNew?
    @State private var tour = AppTour.shared
    @State private var contentResetID = UUID()
    @State private var toolbarState = MainWindowToolbarState()
    @State private var signOutFailurePresented = false
    @State private var guestRefreshTask: Task<Void, Never>?
    @State private var accountResolutionFailOpenGeneration: UInt64?
    @State private var musicSearchReturn: SearchReturn<NavigationItem, NavigationPath>?
    @State private var youtubeSearchReturn: SearchReturn<YouTubeNavigationItem, [YouTubeRoute]>?
    /// Whether authenticated content has been shown for the current signed-in
    /// identity. Distinguishes the first account-scope resolution at startup
    /// (nothing fetched yet) from a real switch away from content that was
    /// already rendered under the unresolved primary scope.
    @State private var hasRenderedAuthenticatedContent = false

    // MARK: - Cached ViewModels (persist across tab switches)

    @State private var homeViewModel: HomeViewModel?
    @State private var exploreViewModel: ExploreViewModel?
    @State private var searchViewModel: SearchViewModel?
    @State private var chartsViewModel: ChartsViewModel?
    @State private var moodsAndGenresViewModel: MoodsAndGenresViewModel?
    @State private var newReleasesViewModel: NewReleasesViewModel?
    @State private var podcastsViewModel: PodcastsViewModel?
    @State private var likedMusicViewModel: PlaylistDetailViewModel?
    @State private var libraryViewModel: LibraryViewModel?
    @State private var historyViewModel: HistoryViewModel?

    /// Navigation path for the Liked Music route.
    @State private var likedMusicNavigationPath = NavigationPath()

    init(
        navigationSelection: Binding<NavigationItem?>,
        youtubeNavigationSelection: Binding<YouTubeNavigationItem?>,
        homeRefreshRequestID: Binding<Int>,
        didCompleteStartupPlaybackCleanup: Binding<Bool>,
        client: any YTMusicClientProtocol,
        youtubeClient: any YouTubeClientProtocol
    ) {
        self._navigationSelection = navigationSelection
        self._youtubeNavigationSelection = youtubeNavigationSelection
        self._homeRefreshRequestID = homeRefreshRequestID
        self._didCompleteStartupPlaybackCleanup = didCompleteStartupPlaybackCleanup
        self.client = client
        self.youtubeClient = youtubeClient
        _youtubeStore = State(initialValue: YouTubeViewModelStore(client: youtubeClient))
        _homeViewModel = State(initialValue: HomeViewModel(client: client))
        _exploreViewModel = State(initialValue: ExploreViewModel(client: client))
        _searchViewModel = State(initialValue: SearchViewModel(client: client))
        _chartsViewModel = State(initialValue: ChartsViewModel(client: client))
        _moodsAndGenresViewModel = State(initialValue: MoodsAndGenresViewModel(client: client))
        _newReleasesViewModel = State(initialValue: NewReleasesViewModel(client: client))
        _podcastsViewModel = State(initialValue: PodcastsViewModel(client: client))
        _likedMusicViewModel = State(
            initialValue: PlaylistDetailViewModel(
                playlist: LikedMusicPlaylist.playlist,
                client: client
            )
        )
        _libraryViewModel = State(initialValue: LibraryViewModel(client: client))
        _historyViewModel = State(initialValue: HistoryViewModel(client: client))
    }

    /// Access to the app delegate for persistent WebView.
    private var appDelegate: AppDelegate? {
        NSApplication.shared.delegate as? AppDelegate
    }

    var body: some View {
        self.accountLifecycleContent
            .task {
                NowPlayingManager.shared.configure(playerService: self.playerService)
            }
            .task(id: self.accountService.currentAccount?.id) {
                // Keep PodcastsViewModel in sync with the active account so
                // 404 / empty results are recorded against the right account.
                let accountId = self.accountService.currentAccount?.id
                if let accountId {
                    self.podcastsAvailability.activateAccount(accountId)
                }
                self.podcastsViewModel?.configure(
                    availabilityService: self.podcastsAvailability,
                    accountId: accountId
                )
            }
            .task(id: self.podcastsProbeTaskID) {
                // Probe podcasts availability in the background when the
                // initial account resolves for an authenticated session.
                guard self.podcastsProbeTaskID != nil else { return }
                // Brief delay so post-login cookies have a chance to settle
                // into the data store the API client reads from. This does not
                // block content rendering.
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                await self.podcastsAvailability.probe(
                    for: self.accountService.currentAccount?.id,
                    using: self.client
                )
            }
            .task(id: self.accountResolutionGateTaskID) {
                self.accountResolutionFailOpenGeneration = nil
                guard let authGeneration = self.accountResolutionGateTaskID else { return }

                do {
                    try await Task.sleep(for: Self.accountResolutionGateTimeout)
                } catch {
                    return
                }
                guard self.accountResolutionGateTaskID == authGeneration else { return }
                self.accountResolutionFailOpenGeneration = authGeneration
            }
            .onChange(of: self.likeStatusManager.lastLikeEventBatch) { _, batch in
                guard let batch, batch.accountID == self.likeStatusManager.activeAccountID else { return }
                for event in batch.events {
                    // Global sync 1: keep PlayerService.currentTrackLikeStatus in sync
                    if let currentVideoId = self.playerService.currentTrack?.videoId,
                       event.videoId == currentVideoId
                    {
                        self.playerService.currentTrackLikeStatus = event.status
                    }

                    // Global sync 2: keep Liked Music list in sync when the active
                    // Liked Music detail view is not already forwarding this event.
                    if self.navigationSelection != .likedMusic {
                        self.likedMusicViewModel?.handleLikeStatusChange(event)
                    }
                }
            }
            .onChange(of: self.appIntentsLibrary, initial: true) { _, library in
                guard let library else { return }
                AppIntentsBridge.shared.updateLibrary(library)
            }
            .onChange(of: self.libraryViewModel?.currentAccountScopeGeneration) { oldGeneration, _ in
                // An account switch empties the Library, possibly mid-load. Drop the previous
                // account's snapshot now rather than when the new account's Library loads.
                guard oldGeneration != nil else { return }
                AppIntentsBridge.shared.updateLibrary(.empty)
            }
    }

    /// The Library as Shortcuts, Siri, and Spotlight should see it: empty when no personal
    /// account is signed in, and nil (keep the last snapshot) while it is still loading.
    private var appIntentsLibrary: AppIntentsLibrary? {
        guard !self.authService.state.isInitializing else { return nil }
        guard self.authService.hasLibrary else { return .empty }
        guard let libraryViewModel = self.libraryViewModel, libraryViewModel.loadingState == .loaded else {
            return nil
        }
        return AppIntentsLibrary(playlists: libraryViewModel.playlists, albums: libraryViewModel.albums)
    }

    private var windowChrome: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if self.authService.isCookieRestoreUnavailable {
                    SignInRequiredView(
                        title: String(localized: "Sign-In Temporarily Unavailable"),
                        message: String(localized: "Specto could not read saved sign-in data. Retry to restore your session.")
                    )
                } else if self.authService.state.isInitializing {
                    // Show loading while checking login status to avoid guest-content flash
                    self.initializingView
                } else if self.authService.hasPersonalAccount {
                    if self.canRenderAuthenticatedContent {
                        self.mainContent
                            .onAppear { self.hasRenderedAuthenticatedContent = true }
                    } else {
                        // Give the initial account fetch a bounded chance to restore
                        // the selected primary or brand account before requests start.
                        self.initializingView
                    }
                } else if self.didCompleteStartupPlaybackCleanup {
                    // Guest mode: public browsing/search/playback remains available
                    // without login. Personal routes render sign-in prompts below.
                    self.mainContent
                } else {
                    // Hold restored account playback/queue metadata out of the
                    // guest shell until startup cleanup has finished.
                    self.initializingView
                }
            }
            .onAppear {
                DiagnosticsLogger.app.info("MainWindow: UI appeared")
            }

            // Persistent WebView - eager once logged in, and mounted on demand for guest playback.
            // Uses a SINGLETON WebView instance that persists for the app lifetime.
            // Keep it as a hidden 1×1 anchor for audio playback; do not reveal a mini overlay.
            // Keep authenticated Home available while restoration defers watch loading.
            // Let the video or mini-player window own the WebView while visible.
            if !self.authService.isCookieRestoreUnavailable,
               !self.playerService.shouldHostPlaybackInMiniPlayer,
               Self.shouldMountPersistentPlayer(
                   isLoggedIn: self.authService.state.isLoggedIn,
                   pendingVideoId: self.playerService.pendingPlayVideoId,
                   isPendingRestoredLoadDeferred: self.playerService.isPendingRestoredLoadDeferred,
                   // The video window or the full screen player shows the video.
                   showVideo: self.playerService.showVideo || self.playerService.isNowPlayingVideoVisible,
                   holdsPlaybackPageUnloaded: self.playerService.holdsPlaybackPageUnloaded
               )
            {
                PersistentPlayerView(videoId: self.playerService.pendingPlayVideoId, isExpanded: false)
                    .frame(width: 1, height: 1)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .transaction { transaction in
                        transaction.animation = nil
                    }
            }
        }
        .sheet(isPresented: self.$showLoginSheet) {
            LoginSheet()
        }
        .sheet(isPresented: self.$showAddAccountSheet) {
            AddGoogleAccountSheet { archive in
                Task { await self.profileManager.addProfile(archive: archive) }
            }
        }
        .sheet(isPresented: self.$showMoveLibrarySheet) {
            LibraryTransferSheet(
                model: LibraryTransferViewModel(
                    guestLibrary: .shared,
                    authService: self.authService,
                    musicClient: self.client,
                    videoClient: self.youtubeClient,
                    takeoutDestination: self.settings.appSource == .video ? .video : .music,
                    // Durable across launches, and nil until the account is resolved.
                    accountScopeID: { [accountService] in accountService.currentFavoritesScopeID }
                ),
                accountName: self.authService.hasPersonalAccount ? self.accountService.currentAccount?.name : nil
            )
        }
        .sheet(isPresented: self.$playerBarCustomization.isPresented) {
            PlayerBarCustomizationSheet(source: self.playerBarCustomization.source)
        }
        .sheet(item: self.$whatsNewToPresent) { presentedWhatsNew in
            WhatsNewView(whatsNew: presentedWhatsNew.whatsNew) {
                self.dismissWhatsNew(presentedWhatsNew)
            }
        }
        .sheet(isPresented: self.showsTourWelcome) {
            TourWelcomeView(showMeAround: self.tour.beginSteps, skip: self.tour.skip)
        }
        .onChange(of: self.isTourBlocked, initial: true) { _, isBlocked in
            self.tour.isBlocked = isBlocked
        }
        .overlay {
            // Command bar overlay - dismisses when clicking outside
            if self.supportsCommandBarUI, self.isCommandBarPresented {
                ZStack {
                    // Background tap area to dismiss
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .accessibilityIdentifier(AccessibilityID.MainWindow.commandBarOverlay)
                        .onTapGesture {
                            self.isCommandBarPresented = false
                        }

                    VStack(spacing: 0) {
                        self.commandBar
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))

                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, MainWindowLayout.aiTaskSurfaceTopPadding)
                }
                .animation(.easeInOut(duration: 0.15), value: self.isCommandBarPresented)
            }
        }
        .overlay(alignment: .top) {
            // Error toast for account switching failures
            AccountErrorToast()
                .padding(.top, 60)
        }
        .frame(minWidth: MainWindowLayout.minimumWidth, minHeight: MainWindowLayout.minimumHeight)
    }

    /// The tour's welcome card, once the window shows its content and
    /// nothing else holds it, as for the tour's popovers (ADR-0067).
    private var showsTourWelcome: Binding<Bool> {
        Binding {
            self.tour.showsWelcome && !self.isTourBlocked
        } set: { isPresented in
            if !isPresented, self.tour.showsWelcome {
                self.tour.skip()
            }
        }
    }

    /// Whether something else holds the window, so the tour's popovers wait:
    /// a sheet, the command bar, or the window still starting up.
    private var isTourBlocked: Bool {
        self.authService.state.isInitializing
            || self.whatsNewToPresent != nil
            || self.showLoginSheet
            || self.playerBarCustomization.isPresented
            || self.isCommandBarPresented
            || self.showMoveLibrarySheet
    }

    private var podcastsProbeTaskID: PodcastsProbeTaskID? {
        guard self.authService.hasPersonalAccount,
              self.accountService.didCompleteAccountResolution
        else { return nil }
        return PodcastsProbeTaskID(
            authGeneration: self.authService.accountIdentityGeneration,
            accountID: self.accountService.currentAccount?.id ?? "primary"
        )
    }

    private var accountResolutionGateTaskID: UInt64? {
        guard self.authService.hasPersonalAccount,
              !self.accountService.didCompleteAccountResolution
        else { return nil }
        return self.authService.accountIdentityGeneration
    }

    private var canRenderAuthenticatedContent: Bool {
        UITestConfig.isUITestMode
            || self.accountService.didCompleteAccountResolution
            || self.accountResolutionFailOpenGeneration == self.authService.accountIdentityGeneration
    }

    private var appLifecycleContent: some View {
        self.windowChrome
            .onChange(of: self.showCommandBar.wrappedValue) { _, newValue in
                if newValue {
                    self.presentCommandBarIfAvailable()
                    self.showCommandBar.wrappedValue = false
                }
            }
            .onChange(of: self.homeRefreshRequestID) { _, _ in
                self.refreshPageOnScreen()
            }
            .onChange(of: self.usesLegacyMacOS15UI) { _, usesLegacyUI in
                if usesLegacyUI {
                    self.isCommandBarPresented = false
                    self.showCommandBar.wrappedValue = false
                }
            }
            .onChange(of: self.showWhatsNew.wrappedValue) { _, newValue in
                if newValue {
                    // Manual trigger from Help menu — fetch exact-version release notes, bypass version store
                    Task { @MainActor in
                        await self.presentCurrentWhatsNew(respectingPresentedVersions: false)
                    }
                    self.showWhatsNew.wrappedValue = false
                }
            }
            .onChange(of: self.authService.state) { oldState, newState in
                self.handleAuthStateChange(oldState: oldState, newState: newState)
            }
            .onChange(of: self.profileManager.switchFailureSequence) {
                self.profileSwitchFailurePresented = true
            }
            // Playlists and albums pinned to the old sidebar join the
            // account's Favorites once its favorites are on screen (ADR-0052).
            .onChange(of: FavoritesManager.shared.activeScopeID, initial: true) {
                FavoritesManager.shared.migrateSidebarPins()
            }
            .onChange(of: self.authService.isGuestModeEnabled) { _, isGuestModeEnabled in
                self.handleGuestModeChange(isGuestModeEnabled: isGuestModeEnabled)
            }
            .onChange(of: self.authService.needsReauth) { _, needsReauth in
                if needsReauth {
                    self.showLoginSheet = true
                }
            }
            .onChange(of: self.authService.loginCleanupRequired) { _, cleanupRequired in
                guard cleanupRequired else { return }
                self.playerService.reloadCurrentTrackForAuthDataStoreChange(usesCookieFreeDataStore: true)
                self.youtubePlayerService.reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: true)
            }
            .onChange(of: self.settings.appSource) { _, source in
                guard source == .video else { return }
                self.playerService.showLyrics = false
                self.playerService.showQueue = false
            }
            .onChange(of: self.playerService.showVideo) { _, showVideo in
                DiagnosticsLogger.player.debug("showVideo onChange triggered: \(showVideo)")
                if showVideo {
                    VideoWindowController.shared.show(
                        playerService: self.playerService,
                        webKitManager: self.webKitManager,
                        authService: self.authService
                    )
                } else {
                    VideoWindowController.shared.close()
                }
            }
    }

    private var accountLifecycleContent: some View {
        self.appLifecycleContent
            .onChange(of: self.accountService.currentAccountScopeID) { oldAccountScope, newAccountScope in
                self.handleAccountScopeChange(oldAccountScope: oldAccountScope, newAccountScope: newAccountScope)
            }
            .onChange(of: self.accountService.verifiedIdentitySequence) { _, _ in
                // Re-point in-flight playback ONLY once the new session identity is
                // verified (DATASYNC_ID confirmed). Driving this off the verified
                // signal — rather than `currentAccount?.id` — avoids reloading the
                // player under an unverified/primary identity on cold-launch brand
                // restore, where `currentAccount` is set before its session pin lands.
                // History is recorded by the playback WebViews' own stats pings, so a
                // track/video still loaded under the previous identity must reload to
                // record to the new account. The shared cookie session covers both.
                guard let verifiedAccountId = self.accountService.verifiedAccountId else { return }
                // Re-verifying the account already in use (every launch re-pins it) keeps
                // the like scope: an account switch already invalidated like state through
                // the account-scope change, and other content loaded before verification
                // is kept too. Bumping it here only made Liked Music drop its pages mid-scroll.
                let isReverification = self.accountService.currentAccount?.id == verifiedAccountId
                self.playerService.reloadCurrentTrackForIdentitySwitch(invalidatesLikeSession: !isReverification)
                if self.youtubePlayerService.currentVideo != nil {
                    self.youtubePlayerService.reloadCurrentVideoForIdentitySwitch()
                }
            }
            .onChange(of: self.podcastsAvailability.availability) { oldValue, newValue in
                // If the user is sitting on the Podcasts tab when it flips
                // unavailable, redirect to Home so they don't end up on a
                // tab that no longer exists.
                if newValue == .unavailable, self.navigationSelection == .podcasts {
                    self.navigationSelection = .home
                }

                // Switching back from an unavailable account keeps the
                // Podcasts VM reset/idle until the probe confirms the new
                // account is available. Eagerly refresh then so the tab does
                // not remain on the prior account's loaded-empty state.
                if oldValue == .unavailable, newValue == .available {
                    Task { @MainActor in
                        await self.podcastsViewModel?.refresh()
                    }
                }
            }
    }

    // MARK: - Main Content

    private func handleAccountScopeChange(oldAccountScope: String?, newAccountScope: String?) {
        let currentAccount = self.accountService.currentAccount
        let newAccountId = self.accountService.currentAccount?.id
        // The first resolution after startup/login goes `nil -> scope` before
        // any authenticated view has rendered, so nothing was fetched under a
        // wrong scope: wire the scope up below but skip the switch teardown
        // (cache wipe + refresh of every surface), which otherwise reloads
        // Home right after its initial page and discards its continuation.
        // Content rendered under the unresolved scope (fail-open timeout, or a
        // retried account fetch) is a real switch and still refreshes.
        let isInitialScopeResolution = oldAccountScope == nil
            && newAccountScope != nil
            && !self.hasRenderedAuthenticatedContent
        if !isInitialScopeResolution {
            self.client.resetSessionStateForAccountSwitch()
            self.youtubeClient.resetSessionStateForAccountSwitch()
            self.likeStatusManager.clearCache()
            LibraryMutationActions.cancelAllPendingLibraryMutations()
        }
        self.libraryViewModel?.activateAccountScope(
            newAccountScope,
            isPrimary: currentAccount?.isPrimary == true
        )
        self.playerService.resetTrackStatus()
        self.searchViewModel?.clear()
        self.podcastsViewModel?.configure(
            availabilityService: self.podcastsAvailability,
            accountId: newAccountId
        )
        if let newAccountId {
            self.podcastsAvailability.activateAccount(newAccountId)
        }
        Task { @MainActor in
            if isInitialScopeResolution {
                guard self.authService.hasPersonalAccount,
                      self.accountService.currentAccountScopeID == newAccountScope
                else { return }

                // These models also supply like and Library status to other views.
                // Seed them without restarting Home or an already-visible tab.
                async let likedMusicLoad: Void? = self.likedMusicViewModel?.ensureLoaded()
                if let libraryViewModel = self.libraryViewModel,
                   libraryViewModel.loadingState == .idle
                {
                    await libraryViewModel.load()
                }
                _ = await likedMusicLoad
                return
            }

            APICache.shared.invalidateAll()
            URLCache.shared.removeAllCachedResponses()

            guard newAccountId != nil else { return }

            self.historyViewModel?.reset()
            // YouTube surfaces are account-scoped too.
            self.resetYouTubeForAccountChange()

            // Brand accounts can have a different region than the
            // primary. Re-probe in the background so the tabs
            // reflect the new account. The tabs may briefly show
            // the prior account's Podcasts state until the probe lands.
            DiagnosticsLogger.auth.info("Account switched, refreshing content and current track metadata...")

            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await self.refreshAllContent()
                }

                if let currentVideoId = self.playerService.currentTrack?.videoId {
                    group.addTask {
                        await self.playerService.fetchSongMetadata(videoId: currentVideoId)
                    }
                }
            }
        }
    }

    /// View → Refresh and the account menu's Refresh: the page on screen.
    private func refreshPageOnScreen() {
        switch self.settings.appSource {
        case .music:
            MusicPageRefresh.shared.request()
        case .video:
            YouTubePageRefresh.shared.request()
        }
    }

    private var mainContent: some View {
        ZStack(alignment: .trailing) {
            // The section on screen fills the window; its tabs are in the
            // toolbar.
            Group {
                if self.settings.appSource == .music {
                    self.detailView(for: self.navigationSelection)
                } else {
                    YouTubeContentView(
                        selection: self.youtubeNavigationSelection,
                        store: self.youtubeStore
                    )
                    // Its stack notes its path for Search's way back.
                    .environment(\.navigationStackKey, .youtube(self.youtubeNavigationSelection ?? .home))
                }
            }
            .id(self.contentResetID)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Right sidebar overlay - either lyrics or queue (mutually exclusive)
            self.rightSidebarOverlay(client: self.client)

            if self.playerService.showFullScreenPlayer, self.settings.appSource == .music {
                FullScreenPlayerView()
                    .ignoresSafeArea()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: self.playerService.showLyrics)
        .animation(.easeInOut(duration: 0.25), value: self.playerService.showQueue)
        .animation(.easeInOut(duration: 0.25), value: self.youtubePlayerService.showsQueue)
        // Outside the sections' navigation stacks, whose own backgrounds
        // leave the window with their first page: a swipe to the left goes
        // forward from any page, and ⇧⌘R refreshes any YouTube page.
        .navigationSwipeForwardTarget()
        .background {
            self.youtubeRefreshShortcut
        }
        // Outside the sections' navigation stacks, so pushed pages keep it.
        // The full screen player has no toolbar items, but keeps the toolbar
        // itself, clear: hiding it would hide the window's traffic lights too.
        .toolbar {
            if self.isShowingFullScreenPlayer {
                FullScreenPlayerToolbarSpacer()
            } else {
                self.mainToolbar
            }
        }
        // Each page shows its own header; the title still names the window
        // in the Window menu.
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(self.isShowingFullScreenPlayer ? .hidden : .automatic, for: .windowToolbar)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width.rounded()
        } action: { width in
            self.toolbarState.windowWidth = width
        }
        .onChange(of: self.navigationSelection) { oldSelection, newSelection in
            self.musicSelectionDidChange(from: oldSelection, to: newSelection)
        }
        .onChange(of: self.youtubeNavigationSelection) { oldSelection, newSelection in
            self.youtubeSelectionDidChange(from: oldSelection, to: newSelection)
        }
        .onChange(of: self.settings.appSource) {
            // The music stacks start over on the way back, and Forward
            // belongs to the source it was made in.
            NavigationHistory.shared.clearForward()
        }
        // A link's YouTube page goes onto the YouTube stack, which outlives
        // source switches, so it's there when the YouTube side shows.
        .onChange(of: self.incomingLinks.youtubeRequest, initial: true) {
            guard let route = self.incomingLinks.takeYouTubeRoute(),
                  let push = IncomingLinkNavigator.route(route, toPushOnto: self.youtubeStore.navigationPath)
            else { return }
            self.youtubeStore.navigationPath.append(push)
        }
        .frame(minWidth: MainWindowLayout.minimumWidth, minHeight: MainWindowLayout.minimumHeight)
        .alert(
            String(localized: "Sign Out Incomplete"),
            isPresented: self.$signOutFailurePresented
        ) {
            Button(String(localized: "Retry")) {
                self.startSignOut()
            }
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text(
                "Specto could not remove saved sign-in data. Try signing out again before quitting.",
                comment: "Sign-out durable storage failure message"
            )
        }
        .alert(
            String(localized: "Couldn't Switch Accounts"),
            isPresented: self.$profileSwitchFailurePresented
        ) {
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text(String(localized: "Try again, or sign in to that account again."))
        }
    }

    // MARK: - Toolbar

    private var mainToolbar: MainWindowToolbar {
        MainWindowToolbar(
            source: self.settings.appSource,
            showsSourceButton: self.settings.appMode == .both,
            canGoBack: NavigationHistory.shared.canGoBack,
            canGoForward: NavigationHistory.shared.canGoForward,
            musicTabs: self.displayedMusicTabs,
            musicSelection: self.navigationSelection,
            youtubeTabs: self.displayedYouTubeTabs,
            youtubeSelection: self.youtubeNavigationSelection,
            state: self.toolbarState,
            selectMusicTab: { self.selectMusicTab($0) },
            selectYouTubeTab: { self.selectYouTubeTab($0) },
            search: { self.toggleSearch() },
            watchPageAsk: self.settings.appSource == .video ? self.youtubeStore.watchPageOnTop?.ask : nil,
            notifications: self.settings.appSource == .video && self.authService.hasLibrary
                ? self.youtubeStore.notifications
                : nil,
            isGuestInbox: self.authService.usesGuestLibrary,
            openNotification: { video in
                self.youtubeStore.navigationPath.append(.watch(video))
            },
            showsAccountPhoto: self.authService.hasPersonalAccount && self.accountService.currentAccount != nil,
            accountMenu: { self.accountMenuState },
            performAccountMenuAction: { self.performAccountMenuAction($0) }
        )
    }

    /// The music tabs the user turned on, less Podcasts where the account
    /// has none.
    private var displayedMusicTabs: [NavigationItem] {
        let tabs = self.settings.musicTabs.visibleTabs.filter { tab in
            tab != .podcasts || self.podcastsAvailability.availability != .unavailable
        }
        return tabs.isEmpty ? [NavigationItem.fallback] : tabs
    }

    private var displayedYouTubeTabs: [YouTubeNavigationItem] {
        self.settings.youtubeTabs.visibleTabs
    }

    /// Picks a music tab; picking the one on screen again goes back to its
    /// first page.
    private func selectMusicTab(_ item: NavigationItem) {
        if self.navigationSelection == item {
            self.sidebarNavigationReselectGenerations.wrappedValue[item, default: 0] += 1
        } else {
            withAnimation(AppAnimation.quick) {
                self.navigationSelection = item
            }
        }
        HapticService.navigation()
    }

    private func selectYouTubeTab(_ item: YouTubeNavigationItem) {
        if self.youtubeNavigationSelection == item {
            self.youtubeStore.navigationPath = []
        } else {
            withAnimation(AppAnimation.quick) {
                self.youtubeNavigationSelection = item
            }
        }
        HapticService.navigation()
    }

    /// The Search button: opens Search, or, on Search, goes back to the page
    /// it covered. Over a page opened from the results, it shows the results
    /// again.
    private func toggleSearch() {
        let onSearchTab = switch self.settings.appSource {
        case .music: self.navigationSelection == .search
        case .video: self.youtubeNavigationSelection == .search
        }
        if onSearchTab, NavigationHistory.shared.canGoBack {
            switch self.settings.appSource {
            case .music: self.selectMusicTab(.search)
            case .video: self.selectYouTubeTab(.search)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                self.searchFocusTrigger.wrappedValue = true
            }
            return
        }
        switch self.settings.appSource {
        case .music where self.navigationSelection == .search:
            self.leaveMusicSearch()
        case .video where self.youtubeNavigationSelection == .search:
            self.leaveYouTubeSearch()
        default:
            self.openSearch()
        }
    }

    /// Opens the source's Search and puts the cursor in its field, as ⌘F
    /// does.
    private func openSearch() {
        switch self.settings.appSource {
        case .music:
            self.navigationSelection = .search
        case .video:
            self.youtubeNavigationSelection = .search
        }
        // After the page is on screen.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            self.searchFocusTrigger.wrappedValue = true
        }
        HapticService.navigation()
    }

    /// Goes back to the tab Search covered, with the page that was on it;
    /// the first tab when Search was on screen from the start.
    private func leaveMusicSearch() {
        let destination = self.musicSearchReturn
            ?? SearchReturn(section: self.displayedMusicTabs.first ?? .home, path: nil)
        if let path = destination.path, !path.isEmpty {
            NavigationHistory.shared.setPendingRestore(path, for: .music(destination.section))
        }
        withAnimation(AppAnimation.quick) {
            self.navigationSelection = destination.section
        }
        HapticService.navigation()
    }

    private func leaveYouTubeSearch() {
        let destination = self.youtubeSearchReturn
            ?? SearchReturn(section: self.displayedYouTubeTabs.first ?? .home, path: nil)
        if let path = destination.path, !path.isEmpty {
            NavigationHistory.shared.setPendingRestore(path, for: .youtube(destination.section))
        }
        withAnimation(AppAnimation.quick) {
            self.youtubeNavigationSelection = destination.section
        }
        HapticService.navigation()
    }

    /// Another section clears Forward; opening Search, however it's opened
    /// (the button, ⌘F, the command bar), notes the section it covers.
    private func musicSelectionDidChange(from oldSelection: NavigationItem?, to newSelection: NavigationItem?) {
        let history = NavigationHistory.shared
        history.clearForward()
        history.discardPendingRestore(unlessFor: .music(newSelection ?? .home))
        if newSelection == .search {
            guard oldSelection != .search else { return }
            let covered = oldSelection ?? .home
            self.musicSearchReturn = SearchReturn(
                section: covered,
                path: history.lastPath(for: .music(covered), as: NavigationPath.self)
            )
        } else {
            self.musicSearchReturn = nil
        }
    }

    private func youtubeSelectionDidChange(from oldSelection: YouTubeNavigationItem?, to newSelection: YouTubeNavigationItem?) {
        let history = NavigationHistory.shared
        history.clearForward()
        history.discardPendingRestore(unlessFor: .youtube(newSelection ?? .home))
        if newSelection == .search {
            guard oldSelection != .search else { return }
            let covered = oldSelection ?? .home
            self.youtubeSearchReturn = SearchReturn(
                section: covered,
                path: history.lastPath(for: .youtube(covered), as: [YouTubeRoute].self)
            )
        } else {
            self.youtubeSearchReturn = nil
        }
    }

    /// ⇧⌘R refreshes in YouTube too, where View → Refresh takes ⌘R (it's
    /// Repeat in YouTube Music).
    private var youtubeRefreshShortcut: some View {
        Button(String(localized: "Refresh")) {
            YouTubePageRefresh.shared.request()
        }
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .disabled(self.settings.appSource != .video)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: - Account Menu

    private var accountMenuState: AccountMenuState {
        let account: AccountMenuState.Account = if self.authService.hasPersonalAccount {
            .personal(
                current: self.accountService.currentAccount,
                isLoading: self.accountService.isLoading,
                failedToLoad: self.accountService.lastError != nil
            )
        } else if self.authService.state.isLoggedIn {
            .guest
        } else {
            .signedOut
        }
        let isGridOnScreen = YouTubeGridZoom.isGridOnScreen(selection: self.youtubeNavigationSelection)
        let zoom = self.settings.youtubeGridZoom
        return AccountMenuState(
            account: account,
            accounts: self.accountService.accounts,
            isSwitchingAccounts: self.accountService.isLoading,
            otherProfiles: self.otherProfileMenuItems,
            canAddProfile: self.profileManager.canAddProfile && self.authService.state.isLoggedIn,
            isSwitchingProfiles: self.profileManager.isBusy || self.authService.isSwitchingGoogleSession,
            isSigningOut: self.toolbarState.isSigningOut,
            source: self.settings.appSource,
            tabs: self.tabMenuItems,
            appearance: self.settings.appearance,
            canZoomIn: isGridOnScreen && YouTubeGridZoom.zoomedIn(from: zoom) != nil,
            canZoomOut: isGridOnScreen && YouTubeGridZoom.zoomedOut(from: zoom) != nil,
            canRefresh: self.settings.appSource == .video || MusicPageRefresh.shared.canRefresh,
            supportsCommandBar: self.supportsCommandBarUI,
            canCreatePlaylist: self.settings.appSource == .music && self.authService.hasLibrary && !self.toolbarState.isCreatingPlaylist,
            lyrics: self.settings.appSource == .video ? self.watchPageLyricsMenuState : nil
        )
    }

    /// The Google accounts saved here other than the signed-in one (ADR-0070).
    private var otherProfileMenuItems: [AccountMenuState.Profile] {
        self.profileManager.profiles
            .filter { $0.id != self.profileManager.activeProfileID }
            .map { profile in
                AccountMenuState.Profile(
                    id: profile.id,
                    title: profile.name.isEmpty ? String(localized: "Google Account") : profile.name,
                    subtitle: profile.maskedEmail
                )
            }
    }

    /// The source's tabs for Tabs in Bar, in the user's order.
    private var tabMenuItems: [AccountMenuState.Tab] {
        switch self.settings.appSource {
        case .music:
            let layout = self.settings.musicTabs
            // Podcasts isn't offered where the account doesn't have it, as
            // the bar leaves it out; and the last tab the bar can show stays.
            let available = layout.order.filter { tab in
                tab != .podcasts || self.podcastsAvailability.availability != .unavailable
            }
            let shownCount = available.count(where: { layout.isVisible($0) })
            return available.map { tab in
                AccountMenuState.Tab(
                    id: tab.id,
                    title: tab.displayName,
                    isVisible: layout.isVisible(tab),
                    canHide: layout.canHide(tab) && shownCount > 1,
                    isSelected: self.navigationSelection == tab
                )
            }
        case .video:
            let layout = self.settings.youtubeTabs
            return layout.order.map { tab in
                AccountMenuState.Tab(
                    id: tab.id,
                    title: tab.displayName,
                    isVisible: layout.isVisible(tab),
                    canHide: layout.canHide(tab),
                    isSelected: self.youtubeNavigationSelection == tab
                )
            }
        }
    }

    private func performAccountMenuAction(_ action: AccountMenuAction) { // swiftlint:disable:this cyclomatic_complexity
        switch action {
        case .signIn:
            self.authService.startLogin()
        case .retryAccounts:
            Task {
                self.accountService.clearError()
                await self.accountService.fetchAccounts()
            }
        case let .switchAccount(id):
            guard let account = self.accountService.accounts.first(where: { $0.id == id }) else { return }
            // A failure shows the account error toast.
            Task { try? await self.accountService.switchAccount(to: account) }
        case let .switchProfile(id):
            // A failure shows the switch alert.
            Task { await self.profileManager.switchToProfile(id: id) }
        case .addProfile:
            self.showAddAccountSheet = true
        case .moveLibrary:
            self.showMoveLibrarySheet = true
        case .guestMode:
            Task { await self.authService.enterGuestMode() }
        case .signOut:
            self.startSignOut()
        case .settings:
            self.openSettings()
        case let .toggleTab(id):
            self.toggleTab(id: id)
        case let .openTab(id):
            switch self.settings.appSource {
            case .music:
                if let tab = NavigationItem.tab(id: id) {
                    self.selectMusicTab(tab)
                }
            case .video:
                if let tab = YouTubeNavigationItem.tab(id: id) {
                    self.selectYouTubeTab(tab)
                }
            }
        case .customizeTabs:
            PlayerBarCustomization.shared.present(for: self.settings.appSource, page: .tabs)
        case let .appearance(appearance):
            self.settings.appearance = appearance
        case .refresh:
            self.refreshPageOnScreen()
        case .zoomIn:
            YouTubeGridZoom.zoomIn()
        case .zoomOut:
            YouTubeGridZoom.zoomOut()
        case .commandBar:
            self.presentCommandBarIfAvailable()
        case .newPlaylist:
            self.presentCreatePlaylistDialog()
        case .customizePlayerBar:
            PlayerBarCustomization.shared.present(for: self.settings.appSource)
        case .customizeWatchPage:
            PlayerBarCustomization.shared.presentWatchPage()
        case .findLyrics:
            self.youtubeStore.watchPageOnTop?.lyrics.findLyrics()
        case .searchLyricsAgain:
            self.youtubeStore.watchPageOnTop?.lyrics.showSearch()
        }
    }

    /// Find Lyrics in the account menu, for the watch page on top.
    private var watchPageLyricsMenuState: AccountMenuState.Lyrics? {
        guard let lyrics = self.youtubeStore.watchPageOnTop?.lyrics, lyrics.isAvailable else { return nil }
        switch lyrics.state {
        case .idle: return .canFind
        case .searching: return .searching
        case .found, .notFound, .failed, .editing: return .canSearchAgain
        }
    }

    /// Shows or hides a tab of the source on screen; the last one stays.
    private func toggleTab(id: String) {
        withAnimation(AppAnimation.quick) {
            switch self.settings.appSource {
            case .music:
                guard let tab = NavigationItem.tab(id: id) else { return }
                self.settings.musicTabs.setVisible(!self.settings.musicTabs.isVisible(tab), for: tab)
            case .video:
                guard let tab = YouTubeNavigationItem.tab(id: id) else { return }
                self.settings.youtubeTabs.setVisible(!self.settings.youtubeTabs.isVisible(tab), for: tab)
            }
        }
    }

    /// Signs out through the account switcher's flow; a failure to remove
    /// the saved sign-in offers Retry.
    private func startSignOut() {
        Task { @MainActor in
            guard !self.toolbarState.isSigningOut else { return }
            self.toolbarState.isSigningOut = true
            defer { self.toolbarState.isSigningOut = false }

            // Another account saved here signs in afterwards (ADR-0070).
            let disposition = await AccountSwitcherSignOutFlow.perform {
                await self.profileManager.signOutActiveProfile()
            }
            if disposition == .presentFailure {
                self.signOutFailurePresented = true
            }
        }
    }

    /// New Playlist… in the account menu, which the sidebar's Playlists
    /// header used to offer: creates an empty playlist and shows Library,
    /// where it's listed.
    private func presentCreatePlaylistDialog() {
        guard !self.toolbarState.isCreatingPlaylist else { return }
        let owner = self.playerService.currentAccountMutationOwner

        SongActionsHelper.presentCreatePlaylistDialog(
            informativeText: "Create a new playlist.",
            request: SongActionsHelper.PlaylistCreationRequest(
                client: self.client,
                videoIds: [],
                whileValid: { self.playerService.acceptsAccountMutationOwner(owner) }
            ),
            onWillCreate: {
                guard !self.toolbarState.isCreatingPlaylist else { return false }
                self.toolbarState.isCreatingPlaylist = true
                return true
            },
            completion: { result in
                self.toolbarState.isCreatingPlaylist = false
                guard self.playerService.acceptsAccountMutationOwner(owner) else { return }

                switch result {
                case .success:
                    self.navigationSelection = .library
                    Task { await self.libraryViewModel?.refresh() }
                case let .failure(failure):
                    SongActionsHelper.presentPlaylistCreationError(failure)
                }
            }
        )
    }

    /// Resets YouTube's account-scoped state, and Forward: the pages it would
    /// open belong to the account they were opened under.
    private func resetYouTubeForAccountChange() {
        self.youtubeStore.resetForAccountChange()
        NavigationHistory.shared.clearForward()
    }

    private var isShowingFullScreenPlayer: Bool {
        self.playerService.showFullScreenPlayer && self.settings.appSource == .music
    }

    private func presentCommandBarIfAvailable() {
        guard self.supportsCommandBarUI else { return }
        self.isCommandBarPresented = true
    }

    private var supportsCommandBarUI: Bool {
        // The command bar is a music/AI feature; it has no role in the
        // YouTube experience, so the sparkle button hides there.
        PlatformCapabilities.supportsCommandBar(usesLegacyMacOS15UI: self.usesLegacyMacOS15UI)
            && self.settings.appSource == .music
            && self.hasPersonalAccount
    }

    /// Right sidebar overlay showing either lyrics or queue as glass panels (mutually exclusive).
    @ViewBuilder
    private func rightSidebarOverlay(client: any YTMusicClientProtocol) -> some View {
        let showRightSidebar = self.settings.appSource == .music
            && (self.playerService.showLyrics || self.playerService.showQueue)

        if self.settings.appSource == .video, self.youtubePlayerService.showsQueue {
            YouTubeQueuePanel()
                .frame(maxHeight: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 76) // Space for the player bar
                .padding(.trailing, 16)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else if showRightSidebar {
            VStack {
                Spacer()

                Group {
                    if self.playerService.showLyrics {
                        if !self.usesLegacyMacOS15UI, #available(macOS 26.0, *) {
                            LyricsView(client: client)
                        } else {
                            SimpleLyricsView(client: client)
                        }
                    } else if self.playerService.showQueue {
                        if self.playerService.queueDisplayMode == .sidepanel {
                            QueueSidePanelView()
                        } else {
                            QueueView()
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 76) // Space for PlayerBar
                .transition(.move(edge: .trailing).combined(with: .opacity))

                Spacer()
            }
            .padding(.trailing, 16)
        }
    }

    /// The music section on screen; Home until one is picked. The window's
    /// one player bar sits under it, outside its navigation stack, so pushed
    /// pages share it and switching tabs keeps it (ADR-0054).
    private func detailView(for item: NavigationItem?) -> some View {
        self.viewForNavigationItem(item ?? .home)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Its stack notes its path for Search's way back.
            .environment(\.navigationStackKey, .music(item ?? .home))
            .musicPlayerBarInset()
    }

    @ViewBuilder
    private var commandBar: some View {
        if !self.usesLegacyMacOS15UI, #available(macOS 26.0, *) {
            CommandBarView(
                client: self.client,
                playerService: self.playerService,
                isPresented: self.$isCommandBarPresented,
                navigationSelection: self.$navigationSelection,
                searchFocusTrigger: self.searchFocusTrigger,
                sidebarNavigationReselectGenerations: self.sidebarNavigationReselectGenerations,
                searchViewModel: self.searchViewModel
            )
        }
    }

    /// Returns the view for a specific navigation item.
    private func viewForNavigationItem(_ item: NavigationItem) -> some View { // swiftlint:disable:this cyclomatic_complexity
        Group {
            switch item {
            case .home:
                if let vm = homeViewModel {
                    HomeView(viewModel: vm)
                        // Bypasses the cached suggestions.
                        .musicPageRefreshable {
                            await vm.refresh()
                        }
                }
            case .explore:
                if let vm = exploreViewModel {
                    ExploreView(viewModel: vm)
                }
            case .search:
                if let vm = searchViewModel {
                    SearchView(viewModel: vm, focusTrigger: self.searchFocusTrigger)
                }
            case .charts:
                if let vm = chartsViewModel {
                    ChartsView(viewModel: vm)
                }
            case .moodsAndGenres:
                if let vm = moodsAndGenresViewModel {
                    MoodsAndGenresView(viewModel: vm)
                }
            case .newReleases:
                if let vm = newReleasesViewModel {
                    NewReleasesView(viewModel: vm)
                }
            case .podcasts:
                if let vm = podcastsViewModel {
                    PodcastsView(viewModel: vm)
                }
            case .likedMusic:
                if self.requiresSignIn(item) {
                    self.signInRequiredView(for: item)
                } else if let vm = likedMusicViewModel {
                    NavigationStack(path: self.$likedMusicNavigationPath) {
                        Group {
                            if !self.usesLegacyMacOS15UI, #available(macOS 26.0, *) {
                                PlaylistDetailView(playlist: LikedMusicPlaylist.playlist, viewModel: vm)
                                    .environment(\.libraryViewModel, self.libraryViewModel)
                            } else {
                                SimplePlaylistDetailView(playlist: LikedMusicPlaylist.playlist, viewModel: vm)
                                    .environment(\.libraryViewModel, self.libraryViewModel)
                            }
                        }
                        .navigationDestinations(client: self.client)
                    }
                    .playerBarMusicNavigation(path: self.$likedMusicNavigationPath)
                    .popsNavigationStackOnSidebarReselect(
                        path: self.$likedMusicNavigationPath,
                        for: .likedMusic
                    )
                    .navigationSwipeBack(path: self.$likedMusicNavigationPath)
                }
            case .library:
                if self.requiresSignIn(item) {
                    self.signInRequiredView(for: item)
                } else if let vm = libraryViewModel {
                    LibraryView(viewModel: vm)
                }
            case .history:
                if self.requiresSignIn(item) {
                    self.signInRequiredView(for: item)
                } else if let vm = historyViewModel {
                    HistoryView(viewModel: vm)
                }
            }
        }
        .environment(\.libraryViewModel, self.libraryViewModel)
    }

    private var hasPersonalAccount: Bool {
        self.authService.hasPersonalAccount
    }

    private func requiresSignIn(_ item: NavigationItem) -> Bool {
        item.requiresSignIn && !self.authService.hasLibrary
    }

    private func signInRequiredView(for item: NavigationItem) -> some View {
        SignInRequiredView(
            title: String(localized: "Sign in to use \(item.displayName)"),
            message: String(localized: "Specto works without login for public browsing, search, and playback. Sign in to access personal music collections.")
        )
    }

    /// View shown while checking initial login status.
    private var initializingView: some View {
        VStack(spacing: 16) {
            SpectoAppIcon(size: 96)
            // The app's name, not a phrase: the same in every language.
            Text(verbatim: "Specto")
                .font(.title2.weight(.semibold))
            ProgressView()
                .controlSize(.regular)
                .frame(width: 20, height: 20)
        }
        .frame(minWidth: MainWindowLayout.minimumWidth, minHeight: MainWindowLayout.minimumHeight)
    }

    private func handleAuthStateChange(oldState: AuthService.State, newState: AuthService.State) {
        self.accountService.authenticationIdentityDidChange()
        self.profileManager.authStateDidChange()
        switch newState {
        case .initializing:
            // Still checking login status, do nothing
            break
        case .loggedOut:
            self.hasRenderedAuthenticatedContent = false
            let isReauthTransition = self.authService.needsReauth
            let crossedSignOutBoundary = oldState.isLoggedIn && !isReauthTransition
            let shouldRefreshGuestContent = crossedSignOutBoundary || oldState.isInitializing || isReauthTransition
            if crossedSignOutBoundary {
                self.playerService.clearPlaybackForSignOut()
                self.youtubePlayerService.stop()
            }
            if shouldRefreshGuestContent {
                self.client.resetSessionStateForAccountSwitch()
                self.youtubeClient.resetSessionStateForAccountSwitch()
                self.rebuildMusicViewModels()
                self.resetYouTubeForAccountChange()
                // Reset podcasts availability so the next sign-in re-probes
                // the endpoint.
                self.podcastsAvailability.reset()
            }
            if !isReauthTransition {
                self.normalizeGuestSelections()
                self.accountService.clearAccounts()
                GuestLibraryScopes.enter()
            }
            if shouldRefreshGuestContent {
                self.scheduleGuestContentRefresh()
            }
        case .loggingIn:
            self.showLoginSheet = true
        case .loggedIn:
            self.guestRefreshTask?.cancel()
            self.guestRefreshTask = nil
            // Switching to another saved Google account changes the session
            // without leaving loggedIn (ADR-0070).
            let didSwitchGoogleAccounts = oldState.isLoggedIn && oldState != newState
            let shouldRefreshAuthenticatedContent = oldState == .loggingIn || oldState == .loggedOut
                || didSwitchGoogleAccounts
            if didSwitchGoogleAccounts {
                self.podcastsAvailability.reset()
            }
            if shouldRefreshAuthenticatedContent {
                if !self.authService.isGuestModeEnabled {
                    GuestLibraryScopes.leave()
                }
                // Replace any mounted guest/expired models so in-flight responses
                // cannot populate the authenticated shell after login or reauth.
                self.client.resetSessionStateForAccountSwitch()
                self.youtubeClient.resetSessionStateForAccountSwitch()
                self.rebuildMusicViewModels(accountId: self.accountService.currentAccount?.id)
                self.resetYouTubeForAccountChange()
                self.playerService.reloadCurrentTrackForAuthDataStoreChange(usesCookieFreeDataStore: false)
                self.youtubePlayerService.reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: false)
            }
            self.showLoginSheet = false
            // Auto-present "What's New" — fetch from GitHub release notes
            if self.whatsNewToPresent == nil {
                Task { @MainActor in
                    await self.presentCurrentWhatsNew()
                }
            }
            // SpectoApp's state-keyed root task owns account loading for every
            // authenticated transition, after startup playback cleanup.
            // If we just completed login/reauth, refresh content. This handles
            // the case where cookies were unavailable during initial load and
            // preserved views that may currently hold auth-expired state.
            if shouldRefreshAuthenticatedContent {
                let authGeneration = self.authService.accountIdentityGeneration
                Task {
                    guard await self.waitForAuthenticatedRefreshReadiness(
                        authGeneration: authGeneration
                    ) else { return }
                    await self.refreshAuthenticatedContent()
                }
            }
        }
    }

    private func waitForAuthenticatedRefreshReadiness(authGeneration: UInt64) async -> Bool {
        let clock = ContinuousClock()
        let accountResolutionDeadline = clock.now + Self.accountResolutionGateTimeout

        do {
            // Keep the existing post-login cookie propagation delay.
            try await Task.sleep(for: .milliseconds(500))
            while !self.accountService.didCompleteAccountResolution,
                  clock.now < accountResolutionDeadline
            {
                try await Task.sleep(for: .milliseconds(50))
            }
        } catch {
            return false
        }

        return !Task.isCancelled
            && self.authService.hasPersonalAccount
            && self.authService.accountIdentityGeneration == authGeneration
    }

    private func handleGuestModeChange(isGuestModeEnabled: Bool) {
        guard self.authService.state.isLoggedIn else { return }
        self.guestRefreshTask?.cancel()
        self.guestRefreshTask = nil
        self.resetYouTubeForAccountChange()
        self.podcastsAvailability.reset()

        if isGuestModeEnabled {
            self.client.resetSessionStateForAccountSwitch()
            self.youtubeClient.resetSessionStateForAccountSwitch()
            self.rebuildMusicViewModels()
            self.playerService.clearPlaybackForGuestStartup()
            self.youtubePlayerService.stop()
            self.normalizeGuestSelections()
            self.scheduleGuestContentRefresh()
        } else {
            self.client.resetSessionStateForAccountSwitch()
            self.youtubeClient.resetSessionStateForAccountSwitch()
            self.rebuildMusicViewModels(accountId: self.accountService.currentAccount?.id)
            self.playerService.reloadCurrentTrackForAuthDataStoreChange(usesCookieFreeDataStore: false)
            self.youtubePlayerService.reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: false)
            Task { @MainActor in
                await self.accountService.fetchAccounts()
                await self.refreshAuthenticatedContent()
            }
        }
    }

    private func rebuildMusicViewModels(accountId: String? = nil) {
        LibraryMutationActions.cancelAllPendingLibraryMutations()
        self.homeViewModel = HomeViewModel(client: self.client)
        self.exploreViewModel = ExploreViewModel(client: self.client)
        self.searchViewModel = SearchViewModel(client: self.client)
        self.chartsViewModel = ChartsViewModel(client: self.client)
        self.moodsAndGenresViewModel = MoodsAndGenresViewModel(client: self.client)
        self.newReleasesViewModel = NewReleasesViewModel(client: self.client)
        let podcastsViewModel = PodcastsViewModel(client: self.client)
        podcastsViewModel.configure(availabilityService: self.podcastsAvailability, accountId: accountId)
        self.podcastsViewModel = podcastsViewModel
        self.likedMusicViewModel = PlaylistDetailViewModel(
            playlist: LikedMusicPlaylist.playlist,
            client: self.client
        )
        let libraryViewModel = LibraryViewModel(client: self.client)
        let currentAccount = self.accountService.currentAccount
        libraryViewModel.activateAccountScope(
            self.accountService.currentAccountScopeID,
            isPrimary: currentAccount?.isPrimary == true
        )
        self.libraryViewModel = libraryViewModel
        self.historyViewModel = HistoryViewModel(client: self.client)
        self.likedMusicNavigationPath = NavigationPath()
        self.contentResetID = UUID()
    }

    private func scheduleGuestContentRefresh() {
        self.guestRefreshTask?.cancel()
        self.guestRefreshTask = Task { @MainActor in
            await self.refreshGuestContent()
            if !Task.isCancelled {
                self.guestRefreshTask = nil
            }
        }
    }

    private func normalizeGuestSelections() {
        if self.navigationSelection?.requiresSignIn == true, !self.authService.hasLibrary {
            self.navigationSelection = .home
        }
        if self.youtubeNavigationSelection?.requiresSignIn == true, !self.authService.hasLibrary {
            self.youtubeNavigationSelection = .home
        }
    }

    private func refreshAuthenticatedContent() async {
        // Parallel initial data fetch for ~40% faster app launch. The podcasts
        // probe is driven separately by the account-keyed task.
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.homeViewModel?.refresh() }
            group.addTask { await self.exploreViewModel?.refresh() }
            group.addTask { await self.libraryViewModel?.load() }
        }
    }

    @MainActor
    private func dismissWhatsNew(_ whatsNew: PresentedWhatsNew) {
        WhatsNewVersionStore().markPresented(whatsNew.requestedVersion)
        self.whatsNewToPresent = nil
    }

    @MainActor
    private func presentCurrentWhatsNew(respectingPresentedVersions: Bool = true) async {
        let currentVersion = WhatsNew.Version.current()
        let whatsNew = await WhatsNewProvider.fetchWhatsNew(
            for: currentVersion,
            respectingPresentedVersions: respectingPresentedVersions
        )

        guard let whatsNew else { return }

        self.whatsNewToPresent = PresentedWhatsNew(
            whatsNew: whatsNew,
            requestedVersion: currentVersion
        )
    }

    /// Refreshes only public guest-safe surfaces after sign-out so prior
    /// account-personalized content is not left visible in the guest shell.
    private func refreshGuestContent() async {
        // These view models are main-actor-bound observable UI state. Keep the
        // refresh calls on the main actor instead of spawning task-group child
        // tasks that capture `self` and mutate UI state off actor.
        await self.homeViewModel?.refresh()
        await self.exploreViewModel?.refresh()
        await self.chartsViewModel?.refresh()
        await self.moodsAndGenresViewModel?.refresh()
        await self.newReleasesViewModel?.refresh()
        await self.youtubeStore.refreshGuestContent()
        // Seed the Guest's likes and library so the player bar and menus show
        // them before those tabs are opened, as the signed-in path does.
        if self.authService.usesGuestLibrary {
            await self.likedMusicViewModel?.ensureLoaded()
            if let libraryViewModel = self.libraryViewModel, libraryViewModel.loadingState == .idle {
                await libraryViewModel.load()
            }
        }
        self.podcastsAvailability.activateAccount(nil)
        if self.podcastsAvailability.availability != .unavailable {
            await self.podcastsViewModel?.refresh()
        }
    }

    /// Refreshes all content when switching accounts.
    ///
    /// This method is called when the user switches between their primary account
    /// and brand accounts, ensuring all views display content for the new account.
    private func refreshAllContent() async {
        // Parallel refresh of all content views.
        // The podcasts refresh is gated on the latest availability
        // signal so a brand-account switch into a region without
        // podcasts doesn't fire the spurious 404 the bug is about. The
        // account-keyed task re-evaluates availability separately.
        let podcastsAvailable = self.podcastsAvailability.availability != .unavailable
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.homeViewModel?.refresh() }
            group.addTask { await self.exploreViewModel?.refresh() }
            group.addTask { await self.chartsViewModel?.refresh() }
            group.addTask { await self.moodsAndGenresViewModel?.refresh() }
            group.addTask { await self.newReleasesViewModel?.refresh() }
            if podcastsAvailable {
                group.addTask { await self.podcastsViewModel?.refresh() }
            }
            group.addTask { await self.likedMusicViewModel?.refresh() }
            group.addTask { await self.historyViewModel?.load() }
            group.addTask { await self.libraryViewModel?.refresh() }
        }
    }
}

// MARK: - NavigationItem

enum NavigationItem: String, Hashable, CaseIterable, Identifiable, Sendable {
    case home = "Home"
    case explore = "Explore"
    case search = "Search"
    case charts = "Charts"
    case moodsAndGenres = "Moods & Genres"
    case newReleases = "New Releases"
    case podcasts = "Podcasts"
    case likedMusic = "Liked Music"
    case library = "Library"
    case history = "History"

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .home:
            String(localized: "Home")
        case .explore:
            String(localized: "Explore")
        case .search:
            String(localized: "Search")
        case .charts:
            String(localized: "Charts")
        case .moodsAndGenres:
            String(localized: "Moods & Genres")
        case .newReleases:
            String(localized: "New Releases")
        case .podcasts:
            String(localized: "Podcasts")
        case .likedMusic:
            String(localized: "Liked Music")
        case .library:
            String(localized: "Library")
        case .history:
            String(localized: "History")
        }
    }

    var icon: String {
        switch self {
        case .home:
            "house"
        case .explore:
            "globe"
        case .search:
            "magnifyingglass"
        case .charts:
            "chart.line.uptrend.xyaxis"
        case .moodsAndGenres:
            "theatermask.and.paintbrush"
        case .newReleases:
            "sparkles"
        case .podcasts:
            "mic.fill"
        case .likedMusic:
            "heart.fill"
        case .library:
            "square.stack.fill"
        case .history:
            "clock.arrow.circlepath"
        }
    }

    var requiresSignIn: Bool {
        switch self {
        case .home, .explore, .search, .charts, .moodsAndGenres, .newReleases, .podcasts:
            false
        case .likedMusic, .library, .history:
            true
        }
    }
}

#Preview {
    @Previewable @State var navSelection: NavigationItem? = .home
    @Previewable @State var youtubeNavSelection: YouTubeNavigationItem? = .home
    @Previewable @State var homeRefreshRequestID = 0
    let authService = AuthService()
    let ytMusicClient = YTMusicClient(authService: authService)
    let accountService = AccountService(ytMusicClient: ytMusicClient, authService: authService)
    MainWindow(
        navigationSelection: $navSelection,
        youtubeNavigationSelection: $youtubeNavSelection,
        homeRefreshRequestID: $homeRefreshRequestID,
        didCompleteStartupPlaybackCleanup: .constant(true),
        client: ytMusicClient,
        youtubeClient: YouTubeClient(authService: authService)
    )
    .environment(authService)
    .environment(PlayerService())
    .environment(WebKitManager.shared)
    .environment(accountService)
    .environment(GoogleProfileManager(
        store: GoogleProfileStore(directory: nil),
        authService: authService,
        accountService: accountService,
        webKitManager: WebKitManager.shared
    ))
}
