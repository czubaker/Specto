import SwiftUI

// MARK: - YouTubeContentView

/// Content router for the YouTube (video) experience: the section the
/// toolbar's tabs (or Search) selected, with its navigation stack.
///
/// Mirrors `MainWindow.detailView`/`viewForNavigationItem` on the music side.
struct YouTubeContentView: View {
    let selection: YouTubeNavigationItem?
    @Bindable var store: YouTubeViewModelStore

    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var youtubePlayer

    /// The section on screen; Home until one is picked.
    private var section: YouTubeNavigationItem {
        self.selection ?? .home
    }

    /// The stack's pages, which are the tab's only once the tab change has handed them over.
    private var path: Binding<[YouTubeRoute]> {
        Binding(
            get: { self.store.path(for: self.section) },
            set: { self.store.setPath($0, for: self.section) }
        )
    }

    var body: some View {
        NavigationStack(path: self.path) {
            // Each navigable view carries its own bar inset
            // (pushed views don't inherit a parent's safeAreaInset).
            self.rootView(for: self.section)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .youtubePagePlayerBarInset(keepsBar: self.section == .shorts)
                .youtubeNavigationDestinations(client: self.store.client)
        }
        .navigationSwipeBack(path: self.path)
        // Each section has a stack of its own; the pages it had open come back
        // with it (`YouTubeTabPages`).
        .id(self.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(self.store)
        .youtubePageBackground()
        // Above the stack, so it shows over every page, pushed ones included.
        .overlay(alignment: .top) {
            YouTubeVideoActionsToast()
        }
        .youtubeGridZoomEqualsShortcut(isEnabled: YouTubeGridZoom.isGridOnScreen(selection: self.selection))
        // A pinch on the trackpad, on the pages Zoom In and Zoom Out apply to.
        .youtubeGridZoomPinch(isEnabled: YouTubeGridZoom.isGridOnScreen(selection: self.selection))
        .onAppear {
            self.store.showsTab(self.section)
            // Refresh requests go to the page on top of this store's stack.
            YouTubePageRefresh.shared.store = self.store
            // Video context menus save through the pages' client.
            YouTubeVideoActions.shared.client = self.store.client
        }
        // Reconcile on (re)mount: switching to the Music source unmounts this
        // view, so the observers below can't see a floating video that finishes
        // or is closed while away. On switching back to YouTube with Home already
        // selected and the path empty, neither `selection` nor the path changes
        // and `YouTubeHomeView.load()` is a no-op — so without this, a conclusion
        // missed during the Music detour would leave the rail stale. The
        // view-model watermark makes this a no-op when nothing was missed.
        .onAppear {
            guard self.selection == .home, self.store.navigationPath.isEmpty else { return }
            self.store.home.refreshContinueWatching(forGeneration: self.youtubePlayer.watchActivityGeneration)
        }
        .onChange(of: self.youtubePlayer.popInRequest) { _, request in
            self.handlePopInRequest(request)
        }
        .onChange(of: self.store.navigationPath) { oldPath, newPath in
            self.handleWatchPageCovering(from: oldPath, to: newPath)
        }
        .onChange(of: self.youtubePlayer.skipNavigationRequest) { _, request in
            self.handleSkipNavigationRequest(request)
        }
        .onChange(of: self.selection) { oldSelection, newSelection in
            // A tab comes back with the pages it was left on; leaving Search
            // puts back the page it covered (NavigationHistory).
            self.store.changeTab(
                from: oldSelection ?? .home,
                to: newSelection ?? .home,
                restoredPath: NavigationHistory.shared.takePendingRestore(
                    for: .youtube(newSelection ?? .home),
                    as: [YouTubeRoute].self
                ),
                playingVideoID: self.youtubePlayer.currentVideo?.videoId
            )
            // Returning to Home with its tab is one way back after watching
            // (watch from any section, then pick Home). Where the path comes back
            // empty, the depth trigger below won't fire; drive
            // the same gated refresh here. The view-model watermark makes it a
            // no-op when no newer watch activity occurred, so the three observers
            // coalesce safely.
            if newSelection == .home {
                self.store.home.refreshContinueWatching(forGeneration: self.youtubePlayer.watchActivityGeneration)
            }
        }
        // Returning to the Home root by popping the drill-in stack (Back from a
        // video opened on Home) rebuilds the Continue Watching rail (a finished
        // video drops out; a partially-watched one appears). Home's reload is
        // keyed on view-model identity, so a navigation pop never re-runs it on
        // its own. The view model gates on the player's monotonic
        // `watchActivityGeneration` against its own watermark, so incidental
        // returns (no new activity) don't re-fetch.
        .onChange(of: self.store.navigationPath.count) { oldDepth, newDepth in
            guard self.selection == .home, newDepth == 0, oldDepth > 0 else { return }
            self.store.home.refreshContinueWatching(forGeneration: self.youtubePlayer.watchActivityGeneration)
        }
        // The user can also be sitting ON the Home root while a video plays in
        // the floating window (it pops out there when navigating away mid-play)
        // and then skips, finishes, drifts, or is closed — no selection/path
        // change fires. Observe `watchConclusionGeneration`, which advances only
        // when a watch CONCLUDES with progress (skip/finish/drift/stop), NOT on a
        // bare start: a video merely starting while Home is visible has no new
        // resume state, and refreshing then would advance the watermark and
        // swallow the progress that accrues afterward. The value passed to the
        // model stays `watchActivityGeneration` (the gate). Gated to the Home
        // root so it doesn't fetch while drilled in or on another section.
        .onChange(of: self.youtubePlayer.watchConclusionGeneration) { _, _ in
            guard self.selection == .home, self.store.navigationPath.isEmpty else { return }
            self.store.home.refreshContinueWatching(forGeneration: self.youtubePlayer.watchActivityGeneration)
        }
    }

    /// A skip changed the video while docked inline: open the new video's
    /// watch view so the surface has a home.
    private func handleSkipNavigationRequest(_ request: YouTubeVideo?) {
        guard let video = request else { return }
        defer {
            self.youtubePlayer.consumeSkipNavigationRequest()
        }
        self.store.navigationPath.append(YouTubeRoute.watch(video))
    }

    /// A page pushed over a watch page (a channel, a playlist) hides it without
    /// making it disappear, so its video would keep playing where nobody sees
    /// it. Hand it off as leaving the page does: shrink into the player bar,
    /// pop out to the floating window, or stop, as Settings says. Coming back
    /// to that watch page docks the video again. A video pushed over a video
    /// takes playback itself.
    private func handleWatchPageCovering(from oldPath: [YouTubeRoute], to newPath: [YouTubeRoute]) {
        switch YouTubeWatchPageCovering.change(from: oldPath, to: newPath) {
        case let .covered(videoId):
            self.youtubePlayer.inlineSurfaceWillDisappear(videoId: videoId)
        case let .revealed(video):
            if self.youtubePlayer.currentVideo?.videoId == video.videoId {
                let location = self.youtubePlayer.surfaceLocation
                if location == .floating || location == .playerBar {
                    self.youtubePlayer.dockInline()
                }
                self.youtubePlayer.activeInlineVideoId = video.videoId
            } else if self.youtubePlayer.currentVideo == nil {
                // Stopped while covered (Stop chosen, or the floating window
                // or the player bar's video closed): play it again, as opening
                // the page does.
                self.youtubePlayer.play(
                    video: video,
                    usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore
                )
                self.youtubePlayer.activeInlineVideoId = video.videoId
            }
        case nil:
            break
        }
    }

    /// Docks a video from the pop-out window or the player bar back into a
    /// watch view: adopts the one that is already open for this video, or
    /// pushes a fresh watch route.
    private func handlePopInRequest(_ request: YouTubeVideo?) {
        guard let video = request else { return }
        defer {
            self.youtubePlayer.consumePopInRequest()
        }

        if self.youtubePlayer.activeInlineVideoId == video.videoId {
            self.youtubePlayer.dockInline()
        } else {
            self.store.navigationPath.append(YouTubeRoute.watch(video))
        }
    }

    @ViewBuilder
    private func rootView(for item: YouTubeNavigationItem) -> some View {
        // The Guest keeps these sections on this Mac (ADR-0069).
        if item.requiresSignIn, !self.authService.hasLibrary {
            SignInRequiredView(
                title: String(localized: "Sign in to use \(item.displayName)"),
                message: String(localized: "Specto works without login for public YouTube search, discovery, and playback. Sign in to access personal video collections.")
            )
        } else {
            self.publicOrAuthenticatedRootView(for: item)
        }
    }

    @ViewBuilder
    private func publicOrAuthenticatedRootView(for item: YouTubeNavigationItem) -> some View {
        switch item {
        case .home:
            YouTubeHomeView(viewModel: self.store.home)
        case .search:
            YouTubeSearchView(viewModel: self.store.search)
        case .explore:
            YouTubeExploreView(viewModel: self.store.explore)
        case .shorts:
            YouTubeShortsView(viewModel: self.store.shorts)
        case .subscriptions:
            YouTubeSubscriptionsView(viewModel: self.store.subscriptions)
        case .likedVideos:
            // "LL" is YouTube's fixed liked-videos playlist.
            YouTubePlaylistDetailView(playlistId: "LL", client: self.store.client, tab: .likedVideos)
        case .watchLater:
            // "WL" is YouTube's fixed Watch Later playlist.
            YouTubePlaylistDetailView(playlistId: "WL", client: self.store.client, tab: .watchLater)
        case .playlists:
            YouTubePlaylistsView(viewModel: self.store.playlists)
        case .history:
            YouTubeHistoryView(viewModel: self.store.history)
        }
    }
}

// MARK: - YouTubeWatchPageCovering

/// How a change to the YouTube stack affects the watch page under it.
enum YouTubeWatchPageCovering: Equatable {
    /// A page other than a video was pushed over the watch page for `videoId`.
    case covered(videoId: String)
    /// Going back uncovered the watch page for `video`.
    case revealed(YouTubeVideo)

    static func change(from oldPath: [YouTubeRoute], to newPath: [YouTubeRoute]) -> Self? {
        if newPath.count > oldPath.count, newPath.starts(with: oldPath), case let .watch(covered)? = oldPath.last {
            // A video pushed over a video takes playback itself.
            if case .watch = newPath.last {
                return nil
            }
            return .covered(videoId: covered.videoId)
        }
        if newPath.count < oldPath.count, oldPath.starts(with: newPath), case let .watch(revealed)? = newPath.last {
            return .revealed(revealed)
        }
        return nil
    }
}
