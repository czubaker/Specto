import SwiftUI

// MARK: - FullScreenPlayerView

/// Now-playing view that covers the main window, laid out like Apple Music's full screen
/// player: artwork, track info and transport controls on the left, lyrics or the queue on
/// the right, over a blurred copy of the artwork. Closing it reveals the untouched window below.
/// A track with a music video shows the video in place of the artwork (ADR-0064).
struct FullScreenPlayerView: View {
    /// Content shown beside the player column.
    enum SidePane {
        case lyrics
        case queue
    }

    @Environment(PlayerService.self) private var playerService
    @Environment(AuthService.self) private var authService
    @Environment(\.usesLegacyMacOS15UI) private var usesLegacyMacOS15UI
    @State private var seekState = MiniPlayerSeekState()
    @State private var sidePane: SidePane? = .lyrics
    /// Where the window's traffic lights are, so the top capsules sit level
    /// with them; nil until read.
    @State private var trafficLights: TrafficLightsFrame?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size

            ZStack {
                self.backdrop

                HStack(spacing: 0) {
                    let showsVideo = self.playerService.isNowPlayingVideoVisible
                    let columnWidth = Self.playerColumnWidth(for: size, showsSidePane: self.sidePane != nil, showsVideo: showsVideo)
                    let mediaWidth = showsVideo
                        ? Self.videoWidth(for: size, columnWidth: columnWidth)
                        : Self.artworkSize(for: size, columnWidth: columnWidth)

                    self.playerColumn(mediaWidth: mediaWidth, showsVideo: showsVideo)
                        .frame(width: columnWidth)
                        .frame(maxHeight: .infinity)

                    if let sidePane = self.sidePane {
                        self.sidePaneView(sidePane)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.top, 56)
                            .padding(.bottom, 56)
                            .padding(.trailing, 48)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
            .overlay(alignment: .topLeading) { self.windowControls }
            .overlay(alignment: .topTrailing) {
                NowPlayingVolumeControl()
                    .background { WindowMoveBlocker() }
                    .padding(.top, self.topCapsuleInset)
                    .padding(.trailing, self.topCapsuleInset)
            }
            .background {
                TrafficLightsReader { self.trafficLights = $0 }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottomTrailing) {
                self.sidePaneToggles
                    .padding(Self.chromeInset)
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(AppAnimation.standard, value: self.sidePane)
        .animation(AppAnimation.standard, value: self.playerService.isNowPlayingVideoVisible)
        .onChange(of: self.playerService.isNowPlayingVideoVisible, initial: true) { _, isVisible in
            if isVisible {
                self.playerService.nowPlayingVideoDidAppear()
            } else {
                self.playerService.nowPlayingVideoDidDisappear()
            }
        }
        .onDisappear {
            self.playerService.nowPlayingVideoDidDisappear()
        }
    }

    // MARK: - Layout

    /// Inset of the glass capsules from the window edges.
    private static let chromeInset: CGFloat = 8

    /// The top capsules' height: their 28 pt buttons.
    private static let topCapsuleHeight: CGFloat = 28

    /// The top capsules' inset from the top (and the volume capsule's from the
    /// trailing edge): centered on the traffic lights.
    private var topCapsuleInset: CGFloat {
        guard let trafficLights else { return Self.chromeInset }
        return max(Self.chromeInset, (trafficLights.midY - Self.topCapsuleHeight / 2).rounded())
    }

    /// Leading offset of the close capsule: past the traffic lights, as far
    /// from them as they are apart.
    private var windowControlsLeading: CGFloat {
        guard let trafficLights else { return 78 }
        return (trafficLights.maxX + trafficLights.spacing).rounded()
    }

    static func artworkSize(for size: CGSize, columnWidth: CGFloat) -> CGFloat {
        // Leave room below the artwork for title, seek bar and controls. They
        // take about 180 points, and the top capsules about 56 above, so a
        // window at its smallest (392 points, MainWindowLayout) still fits
        // the floor's 120 below the capsules; the 330 is a roomier margin.
        let byHeight = size.height - 330
        let byWidth = columnWidth - 120
        return max(120, min(byHeight, byWidth, 560))
    }

    /// The player column's width: the whole window alone, half of it beside
    /// lyrics or the queue, and a little more than half for a video, which is
    /// wider than square artwork.
    static func playerColumnWidth(for size: CGSize, showsSidePane: Bool, showsVideo: Bool) -> CGFloat {
        guard showsSidePane else { return size.width }
        return showsVideo ? (size.width * 0.58).rounded() : size.width / 2
    }

    /// A 16:9 video's width, leaving room below for title, seek bar and
    /// controls.
    static func videoWidth(for size: CGSize, columnWidth: CGFloat) -> CGFloat {
        let byHeight = (size.height - 300) * 16 / 9
        let byWidth = columnWidth - 96
        // As tall as the artwork's floor, for the same reason.
        return max(120 * 16 / 9, min(byHeight, byWidth, 1280)).rounded()
    }

    /// The transport controls' widest: they spread across artwork, and stay
    /// together under a wide video.
    private static let maxTransportWidth: CGFloat = 520

    // MARK: - Views

    private var backdrop: some View {
        ZStack {
            Color.black

            if let track = self.playerService.currentTrack {
                SongThumbnailView(song: track, size: 320, cornerRadius: 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(1.8)
                    .blur(radius: 90)
                    .opacity(0.85)
                    .clipped()
            }

            Color.black.opacity(0.25)
        }
        .ignoresSafeArea()
        .overlay { WindowDragHandle() }
    }

    private func playerColumn(mediaWidth: CGFloat, showsVideo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsVideo {
                self.video(width: mediaWidth)
            } else {
                self.artwork(size: mediaWidth)
            }

            self.trackInfo(fontSize: max(14, min(20, min(mediaWidth, 560) * 0.05)))
                .padding(.top, 16)

            Group {
                if self.playerService.isShowingAd {
                    // The indicator bottom-aligns in a 30 pt frame; lift it onto the seek bar's line.
                    PlayerBarAdIndicator()
                        .padding(.top, -14)
                } else {
                    MiniPlayerSeekSection(state: self.seekState, style: .nowPlaying)
                }
            }
            // Same height for both, so the controls below don't jump when an ad starts.
            .frame(height: 36, alignment: .top)
            .padding(.top, 18)

            self.transportControls
                .frame(maxWidth: Self.maxTransportWidth)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
        }
        .frame(width: mediaWidth)
    }

    /// The music video, playing with the song: the playback page itself,
    /// moved here from the hidden player. Clicks don't reach it, so a click
    /// can't pause the page behind the controls' back.
    private func video(width: CGFloat) -> some View {
        // Rounded by its own layer, which clips the page's video with it.
        VideoWebViewContainer(videoId: self.playerService.pendingPlayVideoId, cornerRadius: CornerRadius.large)
            .frame(width: width, height: (width * 9 / 16).rounded())
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Video"))
            .accessibilityIdentifier(AccessibilityID.FullScreenPlayer.video)
    }

    private func artwork(size: CGFloat) -> some View {
        Group {
            if let track = self.playerService.currentTrack {
                SongThumbnailView(song: track, size: size, cornerRadius: CornerRadius.large)
            } else {
                RoundedRectangle.rounded(CornerRadius.large)
                    .fill(.white.opacity(0.12))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.32, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(width: size, height: size)
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
    }

    private func trackInfo(fontSize: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(self.playerService.currentTrack?.title ?? String(localized: "Not Playing"))
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                // Closes the full screen view and lets the visible player bar open the artist page.
                Button(action: self.openArtist) {
                    Text(self.subtitle)
                        .font(.system(size: fontSize))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(self.playerService.currentTrack == nil)
                .pointerStyle(.link)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let track = self.playerService.currentTrack {
                if self.authService.hasPersonalAccount {
                    self.circleButton(
                        systemName: self.playerService.currentTrackLikeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup",
                        label: String(localized: "Like"),
                        accessibilityValue: Self.likeAccessibilityValue(for: self.playerService.currentTrackLikeStatus)
                    ) {
                        HapticService.toggle()
                        self.playerService.likeCurrentTrack()
                    }
                }

                Menu {
                    self.moreMenu(for: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.14), in: .circle)
                        .contentShape(.circle)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "More"))
                .accessibilityLabel(String(localized: "More"))
            }
        }
    }

    private func moreMenu(for track: Song) -> some View {
        SongContextMenu(
            song: track,
            client: self.playerService.ytMusicClient,
            libraryToggle: SongLibraryToggle(
                isInLibrary: self.playerService.currentTrackInLibrary,
                toggle: { self.playerService.toggleLibraryStatus() }
            ),
            // The overlay has no navigation stack: artist pages go through the player bar,
            // and albums have no such route.
            showsGoToArtist: true,
            showsGoToAlbum: false,
            navigate: { destination in
                if destination is Artist {
                    self.openArtist()
                }
            }
        )
    }

    private var transportControls: some View {
        HStack(spacing: 0) {
            self.controlButton(
                systemName: "shuffle",
                size: 15,
                isActive: self.playerService.shuffleEnabled,
                label: String(localized: "Shuffle"),
                accessibilityValue: Self.shuffleAccessibilityValue(for: self.playerService.shuffleMode)
            ) {
                // Same cycle as the player bar, so Smart Shuffle stays reachable here.
                HapticService.toggle()
                self.playerService.cycleShuffleMode()
            }

            Spacer(minLength: 8)

            self.controlButton(systemName: "backward.fill", size: 24, label: String(localized: "Previous track")) {
                Task { await self.playerService.previous() }
            }
            .disabled(self.playerService.currentEpisode != nil)

            Spacer(minLength: 8)

            self.controlButton(
                systemName: self.playerService.isPlaying ? "pause.fill" : "play.fill",
                size: 32,
                label: self.playerService.isPlaying ? String(localized: "Pause") : String(localized: "Play")
            ) {
                Task { await self.playerService.playPause() }
            }
            .contentTransition(.symbolEffect(.replace))

            Spacer(minLength: 8)

            self.controlButton(systemName: "forward.fill", size: 24, label: String(localized: "Next track")) {
                Task { await self.playerService.next() }
            }
            .disabled(self.playerService.currentEpisode != nil)

            Spacer(minLength: 8)

            self.controlButton(
                systemName: self.playerService.repeatMode == .one ? "repeat.1" : "repeat",
                size: 15,
                isActive: self.playerService.repeatMode != .off,
                label: String(localized: "Repeat"),
                accessibilityValue: Self.repeatAccessibilityValue(for: self.playerService.repeatMode)
            ) {
                self.playerService.cycleRepeatMode()
            }
        }
    }

    @ViewBuilder
    private func sidePaneView(_ pane: SidePane) -> some View {
        switch pane {
        case .lyrics:
            if let client = self.playerService.ytMusicClient {
                if !self.usesLegacyMacOS15UI, #available(macOS 26.0, *) {
                    LyricsView(client: client, showsHeader: false, preferredWidth: nil, showsPanel: false)
                } else {
                    SimpleLyricsView(client: client, showsHeader: false, preferredWidth: nil, showsPanel: false)
                }
            }
        case .queue:
            NowPlayingQueueView()
        }
    }

    /// Close and mini player buttons, just past the traffic lights.
    private var windowControls: some View {
        HStack(spacing: 2) {
            NowPlayingGlassIconButton(systemName: "xmark", label: String(localized: "Close"), action: self.close)
                .keyboardShortcut(.cancelAction)

            NowPlayingGlassIconButton(
                systemName: "rectangle.inset.bottomright.filled",
                label: String(localized: "Switch to Mini Player")
            ) {
                HapticService.toggle()
                self.close()
                _ = self.playerService.toggleMiniPlayer(mode: .switchFromMainWindow)
            }
        }
        .padding(.horizontal, 2)
        .compatGlass(interactive: true, in: .capsule)
        .padding(.leading, self.windowControlsLeading)
        .padding(.top, self.topCapsuleInset)
    }

    private var sidePaneToggles: some View {
        HStack(spacing: 2) {
            if self.playerService.canShowCurrentTrackVideo || self.playerService.isNowPlayingVideoHeld {
                self.videoToggle
            }
            self.sidePaneToggle(.lyrics, systemName: "quote.bubble", selectedSystemName: "quote.bubble.fill", label: String(localized: "Lyrics"))
            self.sidePaneToggle(.queue, systemName: "list.bullet", selectedSystemName: "list.bullet", label: String(localized: "Queue"))
        }
        .padding(.horizontal, 2)
        .compatGlass(interactive: true, in: .capsule)
    }

    /// Video in place of the artwork, or the artwork again. Brings the video
    /// over from the video window when that has it.
    private var videoToggle: some View {
        let isShowing = self.playerService.isNowPlayingVideoVisible
        return NowPlayingGlassIconButton(
            systemName: isShowing ? "play.rectangle.fill" : "play.rectangle",
            label: String(localized: "Video"),
            isSelected: isShowing,
            accessibilityValue: isShowing ? String(localized: "Showing") : String(localized: "Hidden")
        ) {
            HapticService.toggle()
            if isShowing {
                self.playerService.prefersVideoInNowPlaying = false
            } else {
                self.playerService.showVideo = false
                self.playerService.prefersVideoInNowPlaying = true
            }
        }
    }

    private func sidePaneToggle(_ pane: SidePane, systemName: String, selectedSystemName: String, label: String) -> some View {
        let isSelected = self.sidePane == pane
        return NowPlayingGlassIconButton(
            systemName: isSelected ? selectedSystemName : systemName,
            label: label,
            isSelected: isSelected,
            accessibilityValue: isSelected ? String(localized: "Showing") : String(localized: "Hidden")
        ) {
            HapticService.toggle()
            self.sidePane = isSelected ? nil : pane
        }
    }

    private func circleButton(
        systemName: String,
        label: String,
        accessibilityValue: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.14), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
    }

    private func controlButton(
        systemName: String,
        size: CGFloat,
        isActive: Bool = false,
        label: String,
        accessibilityValue: String = "",
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isActive ? PackageResourceLookup.brandAccent : .white.opacity(0.92))
                .frame(minWidth: 36, minHeight: 40)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
    }

    // MARK: - Helpers

    static func shuffleAccessibilityValue(for mode: PlayerService.ShuffleMode) -> String {
        switch mode {
        case .off: String(localized: "Off")
        case .on: String(localized: "On")
        case .smart: String(localized: "Smart")
        }
    }

    static func repeatAccessibilityValue(for mode: PlayerService.RepeatMode) -> String {
        switch mode {
        case .off: String(localized: "Off")
        case .all: String(localized: "All")
        case .one: String(localized: "One")
        }
    }

    static func likeAccessibilityValue(for status: LikeStatus) -> String {
        status == .like ? String(localized: "Liked") : String(localized: "Not liked")
    }

    /// "Artist — Album", or just the artist when the album is unknown.
    static func subtitle(for track: Song) -> String {
        let artist = track.artistsDisplay.isEmpty ? String(localized: "Unknown Artist") : track.artistsDisplay
        guard let album = track.album?.title, !album.isEmpty else { return artist }
        return "\(artist) — \(album)"
    }

    private var subtitle: String {
        guard let track = self.playerService.currentTrack else { return "" }
        return Self.subtitle(for: track)
    }

    private func openArtist() {
        self.close()
        self.playerService.requestArtistNavigation()
    }

    private func close() {
        withAnimation(AppAnimation.standard) {
            self.playerService.showFullScreenPlayer = false
        }
    }
}

// MARK: - AccessibilityID.FullScreenPlayer

extension AccessibilityID {
    enum FullScreenPlayer {
        static let video = "fullScreenPlayer.video"
    }
}
