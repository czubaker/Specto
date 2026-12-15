import SwiftUI

// MARK: - PlayerOverlay

/// Specto's controls, drawn over the video, whichever player has it: the own player's picture
/// or YouTube's web player, whose page then never sees a touch and so never shows its own.
///
/// A tap shows or hides them. Two taps on a side move ten seconds that way. Holding the video
/// plays it at double speed. With the controls on the bar (below), a tap plays or pauses instead,
/// as a click on the Mac's video does (`barTaps`). A swipe up opens full screen and a swipe down leaves it, or, on the
/// video's page, sends the video to the mini player. In full screen a pinch fills the screen.
///
/// On a wide iPad the video's page has the Mac's player bar at its foot (`controlsOnBar`), and
/// the controls over the video leave out what the bar has, as the Mac's video has none: the bar
/// plays, skips, seeks and holds the video's settings. What the bar doesn't show stays. The
/// video has no Minimize arrow there and no shade: the bar's picture, the drag down and the top
/// bar's tabs put the page away.
struct PlayerOverlay: View {
    @Environment(YouTubePlayerService.self) private var player

    let isFullScreen: Bool
    /// Leaves the video's page (the video goes on in the mini player). Nil in full screen.
    var onBack: (() -> Void)?
    /// The player bar under the page has the video's controls (`IPadPlayerBarCoverage`). Never in
    /// full screen, which has no bar.
    var controlsOnBar = false

    @State private var own = NativeVideoPlayer.shared
    @State private var controller = MobilePlaybackController.shared
    @State private var sponsorBlock = SponsorBlockController.shared
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubPosition: Double?
    /// The gear's menu is open: the controls stay for as long as it is.
    @State private var isChoosingOptions = false
    @State private var seekFlash: SeekFlash?
    @State private var isBoosting = false
    /// With the controls on the bar: the last tap on a side, and the play or pause it waits to do
    /// unless a second tap makes the two a skip (`barTaps`).
    @State private var sideTap: SideTap?
    @State private var sideTapTask: Task<Void, Never>?

    private struct SideTap {
        var forward: Bool
        var time: ContinuousClock.Instant
    }

    /// What a double tap just did: which way, and how many seconds so far.
    private struct SeekFlash: Equatable {
        var forward: Bool
        var seconds: Int
        var id = UUID()
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.clear
                    .contentShape(.rect)
                    .gesture(self.controlsOnBar ? nil : self.taps(width: proxy.size.width))
                    .gesture(self.controlsOnBar ? self.barTaps(width: proxy.size.width) : nil)
                    .simultaneousGesture(self.hold)
                    .simultaneousGesture(self.swipe)
                    .simultaneousGesture(self.isFullScreen && self.controller.engine == .own ? self.pinch : nil)

                // No shade with the controls on the bar: what is left over the video are single
                // symbols with a shadow of their own.
                if self.showsControls, !self.controlsOnBar {
                    LinearGradient(
                        colors: [.black.opacity(0.55), .black.opacity(0.2), .black.opacity(0.6)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                if let seekFlash = self.seekFlash {
                    SeekFlashView(forward: seekFlash.forward, seconds: seekFlash.seconds)
                        .frame(maxWidth: .infinity, alignment: seekFlash.forward ? .trailing : .leading)
                        .padding(.horizontal, proxy.size.width * 0.1)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if self.player.autoplayPendingVideo != nil {
                    AutoplayCard()
                } else if self.showsControls, self.hasCenterControls {
                    self.centerControls
                        .transition(.opacity)
                } else if self.isWaiting {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .allowsHitTesting(false)
                }

                VStack(spacing: 0) {
                    if self.showsControls {
                        self.topBar
                            .transition(.opacity)
                    } else if self.isBoosting {
                        Label {
                            Text(verbatim: "2×")
                        } icon: {
                            Image(systemName: "forward.fill")
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.6), in: .capsule)
                        .padding(.top, 10)
                        .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                    if let skip = self.sponsorBlock.lastSkip {
                        SkipNotice(skip: skip) {
                            if let start = self.sponsorBlock.undoLastSkip() {
                                self.player.seek(to: start)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .task(id: skip.id) {
                            try? await Task.sleep(for: .seconds(5))
                            self.sponsorBlock.clearLastSkip(id: skip.id)
                        }
                    }
                    if self.showsControls, !self.covers(.fullView) {
                        self.bottomBar
                            .transition(.opacity)
                    }
                    if !self.controlsOnBar {
                        self.scrubber
                    }
                }
                .padding(.horizontal, self.isFullScreen ? max(proxy.safeAreaInsets.leading, 16) : 0)
                .padding(.bottom, self.isFullScreen ? max(proxy.safeAreaInsets.bottom, 12) : 0)
                .padding(.top, self.isFullScreen ? max(proxy.safeAreaInsets.top, 8) : 0)
            }
            .ignoresSafeArea(edges: self.isFullScreen ? .all : [])
        }
        .tint(PackageResourceLookup.brandAccent)
        .animation(.easeInOut(duration: 0.2), value: self.showsControls)
        .animation(.easeOut(duration: 0.2), value: self.seekFlash)
        .animation(.snappy, value: self.sponsorBlock.lastSkip)
        .animation(.easeInOut(duration: 0.15), value: self.isBoosting)
        .onAppear {
            self.scheduleHide()
        }
        .onChange(of: self.player.isPlaying) { _, isPlaying in
            if isPlaying {
                self.scheduleHide()
            } else {
                self.showControls()
            }
        }
        .onChange(of: self.player.currentVideo?.videoId) { _, _ in
            self.scrubPosition = nil
            self.seekFlash = nil
        }
        .task(id: self.player.currentVideo?.videoId) {
            await self.player.refreshPlaybackOptions()
        }
    }

    // MARK: State

    private var showsControls: Bool {
        self.controlsVisible || self.scrubPosition != nil || self.isChoosingOptions
    }

    private var isWaiting: Bool {
        self.player.isPlaybackLoading || (self.controller.engine == .own && self.own.isBuffering)
    }

    private var hasEnded: Bool {
        !self.player.isPlaying && self.player.duration > 0 && self.player.progress >= self.player.duration - 0.6
            && !self.isLive
    }

    private var isLive: Bool {
        self.player.currentVideo?.isLive == true || self.player.isLiveSeekable || self.player.currentMediaIsLive
    }

    private var currentChapter: YouTubeChapter? {
        let position = self.scrubPosition ?? self.player.progress
        return self.player.chapters.last { $0.startTime <= position }
    }

    private func showControls() {
        self.controlsVisible = true
        self.scheduleHide()
    }

    /// Hides the controls after a few seconds of a playing video left alone. An open menu of
    /// the gear is not that: the count starts again when the menu closes.
    private func scheduleHide() {
        self.hideTask?.cancel()
        self.hideTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, self.player.isPlaying, self.scrubPosition == nil, !self.isChoosingOptions
            else { return }
            self.controlsVisible = false
        }
    }

    private func optionsMenu(isOpen: Bool) {
        self.isChoosingOptions = isOpen
        if isOpen {
            self.hideTask?.cancel()
            self.controlsVisible = true
        } else {
            self.scheduleHide()
        }
    }

    // MARK: Gestures

    private func taps(width: CGFloat) -> some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { value in
                if value.location.x < width * 0.4 {
                    self.jump(forward: false)
                } else if value.location.x > width * 0.6 {
                    self.jump(forward: true)
                } else {
                    self.player.playPause()
                }
            }
            .exclusively(before: SpatialTapGesture(count: 1).onEnded { _ in
                if self.controlsVisible {
                    self.hideTask?.cancel()
                    self.controlsVisible = false
                } else {
                    self.showControls()
                }
            })
    }

    /// The taps with the controls on the bar: one plays or pauses, as a click on the Mac's video
    /// does, and two on a side still move ten seconds that way.
    ///
    /// A system double tap would hold every single tap back until it is sure no second follows.
    /// Here the middle of the video answers at once, and a side waits only `sideTapWait` for its
    /// second tap, less than the system's wait.
    private func barTaps(width: CGFloat) -> some Gesture {
        SpatialTapGesture(count: 1).onEnded { value in
            let x = value.location.x
            guard x < width * 0.4 || x > width * 0.6 else {
                self.sideTapTask?.cancel()
                self.sideTap = nil
                self.player.playPause()
                return
            }
            let forward = x > width * 0.6
            let now = ContinuousClock.now
            if let last = self.sideTap, last.forward == forward, now - last.time < Self.sideTapRun {
                // The second tap, or one more in a row: 10, 20, 30.
                self.sideTapTask?.cancel()
                self.sideTap = SideTap(forward: forward, time: now)
                self.jump(forward: forward)
                return
            }
            self.sideTap = SideTap(forward: forward, time: now)
            self.sideTapTask?.cancel()
            self.sideTapTask = Task {
                try? await Task.sleep(for: Self.sideTapWait)
                guard !Task.isCancelled else { return }
                self.sideTap = nil
                self.player.playPause()
            }
        }
    }

    /// How long a tap on a side waits for a second one before it plays or pauses.
    private static let sideTapWait: Duration = .milliseconds(230)
    /// How long after a tap on a side the next one there still counts with it.
    private static let sideTapRun: Duration = .milliseconds(350)

    private func jump(forward: Bool) {
        guard !self.isLive || self.player.isLiveSeekable else { return }
        if forward {
            self.player.seekForward(by: 10)
        } else {
            self.player.seekBackward(by: 10)
        }
        // Taps in a row add up: 10, 20, 30.
        let soFar = self.seekFlash?.forward == forward ? (self.seekFlash?.seconds ?? 0) : 0
        let flash = SeekFlash(forward: forward, seconds: soFar + 10)
        self.seekFlash = flash
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            if self.seekFlash?.id == flash.id {
                self.seekFlash = nil
            }
        }
    }

    /// Holding the video plays it at double speed until the finger lifts.
    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                if case .second(true, _) = value, !self.isBoosting, self.player.isPlaying {
                    self.isBoosting = true
                    self.controlsVisible = false
                    self.controller.setBoosting(true)
                    HapticService.toggle()
                }
            }
            .onEnded { _ in
                if self.isBoosting {
                    self.isBoosting = false
                    self.controller.setBoosting(false)
                }
            }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                guard !self.isBoosting else { return }
                let (dx, dy) = (value.translation.width, value.translation.height)
                guard abs(dy) > abs(dx) * 1.5 else { return }
                if self.isFullScreen {
                    if dy > 60 {
                        YouTubeVideoWindowController.shared.setFullScreen(false, for: self.player)
                    }
                } else if dy < -50 {
                    YouTubeVideoWindowController.shared.setFullScreen(true, for: self.player)
                }
                // Down is the page's own: dragged down by the video, it goes away into the
                // mini player (`WatchPageDrag`).
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onEnded { value in
                self.own.fillsScreen = value.magnification > 1
            }
    }

    // MARK: Controls

    private var topBar: some View {
        HStack(spacing: 4) {
            // No arrow with the controls on the bar: the bar's picture puts the page away.
            if !self.controlsOnBar {
                OverlayButton(
                    systemImage: "chevron.down",
                    label: self.isFullScreen ? String(localized: "Close") : String(localized: "Minimize")
                ) {
                    if self.isFullScreen {
                        YouTubeVideoWindowController.shared.setFullScreen(false, for: self.player)
                    } else {
                        self.onBack?()
                    }
                }
            }
            if self.isFullScreen {
                VStack(alignment: .leading, spacing: 1) {
                    Text(self.player.currentVideo?.title ?? "")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let channel = self.player.currentChannel?.name ?? self.player.currentVideo?.channelName {
                        Text(channel)
                            .font(.caption)
                            .opacity(0.8)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .shadow(radius: 3)
            }
            Spacer(minLength: 8)
            if !self.covers(.airPlay) {
                self.airPlayButton
            }
            if self.controller.canUsePictureInPicture, !self.covers(.pictureInPicture) {
                OverlayButton(
                    systemImage: self.controller.isPictureInPictureActive ? "pip.exit" : "pip.enter",
                    label: String(localized: "Picture in Picture")
                ) {
                    self.controller.togglePictureInPicture()
                }
            }
            if !self.player.captionTracks.isEmpty, !self.covers(.captions) {
                let isOn = self.player.activeCaptionLanguageCode != nil
                OverlayButton(
                    systemImage: isOn ? "captions.bubble.fill" : "captions.bubble",
                    label: String(localized: "Closed captions")
                ) {
                    self.toggleCaptions()
                    self.scheduleHide()
                }
            }
            if PlaybackOptionsButton.hasChoices(player: self.player, leavingOut: self.optionsOnBar) {
                PlaybackOptionsButton(player: self.player, leavingOut: self.optionsOnBar) { isOpen in
                    self.optionsMenu(isOpen: isOpen)
                }
                .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var airPlayButton: some View {
        if self.controller.engine == .own {
            AirPlayButton()
                .frame(width: 44, height: 44)
                .accessibilityLabel(String(localized: "AirPlay"))
        } else {
            OverlayButton(systemImage: "airplayvideo", label: String(localized: "AirPlay")) {
                self.player.showAirPlayPicker()
            }
        }
    }

    private var centerControls: some View {
        HStack(spacing: self.isFullScreen ? 64 : 44) {
            if !self.covers(.previousVideo) {
                OverlayButton(systemImage: "backward.end.fill", label: String(localized: "Previous"), size: 24) {
                    self.player.skipBackward()
                    self.scheduleHide()
                }
            }
            if !self.covers(.playPause) {
                self.playPauseButton
            }
            if !self.covers(.nextVideo) {
                OverlayButton(systemImage: "forward.end.fill", label: String(localized: "Next"), size: 24) {
                    Task { await self.player.skipForward() }
                    self.scheduleHide()
                }
            }
        }
    }

    private var playPauseButton: some View {
        Button {
            self.player.playPause()
            self.scheduleHide()
        } label: {
            ZStack {
                if self.isWaiting, !self.hasEnded {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                } else {
                    Image(systemName: self.hasEnded ? "arrow.counterclockwise" : (self.player.isPlaying ? "pause.fill" : "play.fill"))
                        .font(.system(size: 38, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 72, height: 72)
            .background(.black.opacity(0.25), in: .circle)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(self.player.isPlaying ? String(localized: "Pause") : String(localized: "Play"))
    }

    // MARK: Left to the Player Bar

    /// The bar under the page shows `item`, so the video's own control for it stays away.
    private func covers(_ item: YouTubePlayerBarItem) -> Bool {
        self.controlsOnBar && IPadPlayerBarCoverage.shows(item)
    }

    private var hasCenterControls: Bool {
        !self.covers(.previousVideo) || !self.covers(.playPause) || !self.covers(.nextVideo)
    }

    /// The gear's choices the bar has.
    private var optionsOnBar: Set<PlaybackOptionsButton.Choices> {
        Set(PlaybackOptionsButton.Choices.allCases.filter { self.covers($0.barItem) })
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            if self.controlsOnBar {
                // The bar's timeline has the time; only Full view is left.
            } else if self.isLive {
                Label(String(localized: "Live"), systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.red, in: .capsule)
            } else {
                Text(verbatim: "\(PlaybackTime.text(self.scrubPosition ?? self.player.progress)) / \(PlaybackTime.text(self.player.duration))")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
            }
            if !self.controlsOnBar, let chapter = self.currentChapter {
                Text(verbatim: "· \(chapter.title)")
                    .font(.caption)
                    .lineLimit(1)
                    .opacity(0.85)
            }
            Spacer(minLength: 8)
            OverlayButton(
                systemImage: self.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                label: String(localized: "Full view"),
                size: 16
            ) {
                YouTubeVideoWindowController.shared.setFullScreen(!self.isFullScreen, for: self.player)
            }
        }
        .foregroundStyle(.white)
        .shadow(radius: 3)
        .padding(.leading, 14)
        .padding(.trailing, 2)
    }

    @ViewBuilder
    private var scrubber: some View {
        // Only with the controls: a video with nothing over it has nothing over it, on its
        // page and in full screen alike.
        if self.showsControls, !self.isLive || self.player.isLiveSeekable {
            PlayerScrubber(
                progress: self.player.progress,
                duration: self.player.duration,
                buffered: self.controller.engine == .own ? self.own.bufferedUntil : 0,
                chapters: self.player.chapters,
                segments: self.sponsorBlock.segments,
                isExpanded: true,
                scrubPosition: self.$scrubPosition
            ) { target in
                self.player.seek(to: target)
                self.scheduleHide()
            }
            .overlay { self.framePreview }
            .padding(.horizontal, self.showsControls ? 12 : 0)
        }
    }

    /// The Mac's frame preview at a phone's size: a third of an upright phone's video, so the
    /// frame can be read and the video around it still seen. An iPad has the Mac's.
    private static let framePreviewWidth: CGFloat =
        UIDevice.current.userInterfaceIdiom == .phone ? 128 : StoryboardHoverPreview.previewWidth

    /// The video's frame at the place the finger has dragged to, over the time line and held
    /// inside its ends, as the Mac's bar shows it under the pointer. Only while dragging, where
    /// YouTube gave the video a storyboard, and not on a live stream, whose frames are not there
    /// yet.
    @ViewBuilder
    private var framePreview: some View {
        if let scrubPosition = self.scrubPosition, !self.isLive, self.player.duration > 0,
           let spec = self.player.storyboardSpec
        {
            GeometryReader { proxy in
                let width = Self.framePreviewWidth
                let fraction = min(max(0, scrubPosition / self.player.duration), 1)
                // The frame, the gap and the time under it (`StoryboardHoverPreview`), and
                // room for the finger.
                let height = width * 9 / 16 + 26
                StoryboardHoverPreview(spec: spec, fraction: fraction, duration: self.player.duration, width: width)
                    .position(
                        x: min(max(width / 2, proxy.size.width * fraction), max(width / 2, proxy.size.width - width / 2)),
                        y: -height / 2 - 14
                    )
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// Captions on in the content language when the video has them (else its first track), or off.
    private func toggleCaptions() {
        if self.player.activeCaptionLanguageCode != nil {
            self.player.selectCaptionTrack(languageCode: nil)
            return
        }
        let language = SettingsManager.shared.contentLanguage.apiLanguageCode
        let track = self.player.captionTracks.first { $0.languageCode.hasPrefix(language) } ?? self.player.captionTracks.first
        self.player.selectCaptionTrack(languageCode: track?.languageCode)
    }
}

// MARK: - OverlayButton

/// A white symbol button over the video.
private struct OverlayButton: View {
    let systemImage: String
    let label: String
    var size: CGFloat = 18
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            Image(systemName: self.systemImage)
                .font(.system(size: self.size, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(radius: 3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressableSymbol)
        .accessibilityLabel(self.label)
    }
}

// MARK: - SeekFlashView

/// Shown on the tapped side after a double tap: which way, and by how much.
private struct SeekFlashView: View {
    let forward: Bool
    let seconds: Int

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: self.forward ? "forward.fill" : "backward.fill")
                .font(.title3)
            Text(verbatim: "\(self.forward ? "+" : "−")\(self.seconds)")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .frame(width: 84, height: 84)
        .background(.black.opacity(0.45), in: .circle)
    }
}

// MARK: - SkipNotice

/// Says which marked part SponsorBlock just jumped over, and offers to go back into it.
private struct SkipNotice: View {
    let skip: SponsorBlockController.Skip
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(self.skip.segment.category.color)
                .frame(width: 8, height: 8)
            Text(self.skip.segment.category.title)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            Button(String(localized: "Undo"), action: self.undo)
                .font(.footnote.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.7), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - AutoplayCard

/// After a video ends with Autoplay on: the next video, counting down, with Cancel and Play Now.
private struct AutoplayCard: View {
    @Environment(YouTubePlayerService.self) private var player

    var body: some View {
        if let next = self.player.autoplayPendingVideo {
            VStack(spacing: 10) {
                Text(verbatim: "\(String(localized: "Up Next")) · \(self.player.autoplayCountdownRemaining)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .opacity(0.85)
                Text(next.title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                HStack(spacing: 12) {
                    Button(String(localized: "Cancel")) {
                        self.player.cancelAutoplay()
                    }
                    .buttonStyle(.glass)
                    Button(String(localized: "Play Now")) {
                        self.player.confirmAutoplayNow()
                    }
                    .buttonStyle(.glassProminent)
                }
                .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.65))
        }
    }
}
