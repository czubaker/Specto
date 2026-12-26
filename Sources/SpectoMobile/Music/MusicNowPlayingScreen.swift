import SwiftUI

// MARK: - MusicNowPlayingScreen

/// A song's page: its cover, square, and under it the title, the time line and the buttons.
///
/// A song on YouTube Music is a YouTube video in the same player, and the player needs a place
/// on screen for its picture. Here that place is under the cover. The picture comes out from
/// under it only while YouTube shows something there that wants an answer: its cookie question,
/// or an ad of its own with a Skip button.
struct MusicNowPlayingScreen: View {
    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(WatchPageDrag.self) private var drag

    let video: YouTubeVideo

    @State private var controller = MobilePlaybackController.shared
    @State private var cookieChoice = CookieChoice.shared
    @State private var scrubPosition: Double?
    @State private var showsQueue = false
    @State private var showsLyrics = false
    @State private var showsPlaylists = false
    /// The cover at its full size, once it is known to exist; the list's small one until then.
    @State private var largeCover: URL?
    /// Where the cover stands on the page: put away, it shrinks from there into the mini player.
    @State private var coverFrame: CGRect = .zero
    @State private var miniPlayer = MiniPlayerGeometry.shared

    // swiftformat:disable modifierOrder
    /// The page's own coordinates, which stay put while the page or its cover moves.
    nonisolated private static let pageSpace = "MusicNowPlayingPage"
    // swiftformat:enable modifierOrder

    var body: some View {
        GeometryReader { proxy in
            let side = max(120, min(proxy.size.width - 48, proxy.size.height * 0.46, 520))
            let pageOrigin = proxy.frame(in: .global).origin
            let morph = MiniPlayerMorph(
                progress: self.drag.progress,
                source: self.coverFrame.offsetBy(dx: pageOrigin.x, dy: pageOrigin.y),
                target: self.miniPlayer.pictureFrame,
                screenHeight: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            )
            VStack(spacing: 0) {
                self.topBar
                    .staysBehind(morph)
                Spacer(minLength: 8)
                self.cover(side: side, morph: morph)
                    .zIndex(1)
                Spacer(minLength: 20)
                Group {
                    VStack(spacing: 0) {
                        self.titles
                        MusicTimeline(scrubPosition: self.$scrubPosition)
                            .padding(.top, 18)
                        self.transport
                            .padding(.top, 10)
                    }
                    .frame(maxWidth: max(side, 300))
                    Spacer(minLength: 12)
                    self.bottomBar
                        .frame(maxWidth: max(side, 300))
                }
                .staysBehind(morph)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                self.backdrop
                    .staysBehind(morph)
            }
            // The whole page: there is nothing on it that scrolls.
            .contentShape(.rect)
            .dragsWatchPageDown(travel: morph.travel)
            .coordinateSpace(.named(Self.pageSpace))
            // With no mini player on screen to go into, the page leaves whole.
            .offset(y: morph.slidesWhole ? morph.progress * morph.travel : 0)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: self.$showsQueue) {
            MusicQueueSheet()
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: self.$showsLyrics) {
            LyricsSheet(video: self.song)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: self.$showsPlaylists) {
            AddToPlaylistSheet(video: self.song)
                .presentationDetents([.medium, .large])
        }
        .task {
            self.takeTheVideo()
        }
        .task(id: self.smallCover) {
            guard let large = MusicArtwork.large(self.smallCover, videoId: self.song.videoId),
                  large != self.smallCover,
                  await ImageCache.shared.image(for: large, targetSize: MusicArtwork.coverSize) != nil,
                  !Task.isCancelled
            else { return }
            self.largeCover = large
        }
    }

    /// The song as the player knows it, once the player is on it.
    private var song: YouTubeVideo {
        guard let current = self.player.currentVideo, current.videoId == self.video.videoId else { return self.video }
        return current
    }

    /// The cover the lists show. What was opened without one (a link, a video that came here
    /// from the video's page) has the video's own picture for a cover.
    private var smallCover: URL? {
        self.song.thumbnailURL ?? MusicArtwork.videoPicture(videoId: self.song.videoId)
    }

    /// YouTube's page shows something the user has to see or answer.
    private var pageWantsAttention: Bool {
        self.controller.engine == .web && (self.player.isShowingAd || self.cookieChoice.isWaiting)
    }

    private func takeTheVideo() {
        if self.player.currentVideo?.videoId == self.video.videoId {
            if self.player.isAwayFromPage {
                self.player.dockInline()
            }
        } else {
            self.player.play(
                video: self.video,
                usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore
            )
        }
        self.player.activeInlineVideoId = self.video.videoId
    }

    // MARK: Parts

    private var topBar: some View {
        ZStack {
            Capsule()
                .fill(.white.opacity(0.35))
                .frame(width: 36, height: 5)
                .accessibilityHidden(true)
            HStack {
                Button {
                    self.router.minimizeWatchPage()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressableSymbol)
                .accessibilityLabel(String(localized: "Minimize"))
                Spacer()
                // The same thing on the video's page: its picture, description and comments.
                Button {
                    PlayerPageChoice.shared.pick(.video)
                } label: {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressableSymbol)
                .accessibilityLabel(String(localized: "Video"))
            }
        }
        .padding(.horizontal, -10)
    }

    private func cover(side: CGFloat, morph: MiniPlayerMorph) -> some View {
        // The cover's place on the page, which stays where it is when the cover goes. Measured
        // on the cover itself, or against the screen, the place would be wherever the cover or
        // the page had got to, and the way worked out from there moves it again: the page
        // opened out of the mini player never settled, and the app stood still.
        Color.clear
            .frame(width: side, height: side)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(Self.pageSpace))
            } action: { frame in
                self.coverFrame = frame
            }
            .overlay {
                ZStack {
                    VideoPlayerView(video: self.video, isFullScreen: false)
                    if !self.pageWantsAttention {
                        RemoteImage(url: self.largeCover ?? self.smallCover, targetSize: MusicArtwork.coverSize)
                            .id(self.largeCover)
                            // Over the video's own controls, which belong to the video page.
                            .contentShape(.rect)
                            .onTapGesture {}
                            .transition(.opacity)
                    }
                }
                .frame(width: side, height: side)
                .roundsIntoMiniPlayer(morph, atRest: 14)
                .shadowOnPage(morph)
                .scaleEffect(self.coverIsFullSize || morph.progress > 0 ? 1 : 0.86)
                .animation(.spring(duration: 0.45, bounce: 0.3), value: self.coverIsFullSize)
                .animation(.easeOut(duration: 0.2), value: self.pageWantsAttention)
                .movesIntoMiniPlayer(morph)
            }
    }

    /// The cover is a little smaller while the song is paused.
    private var coverIsFullSize: Bool {
        self.player.isPlaying || self.player.isPlaybackLoading || self.pageWantsAttention
    }

    private var titles: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(self.song.title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                if let artist = self.player.currentChannel?.name ?? self.song.channelName {
                    Button {
                        if let channelId = self.song.channelId {
                            self.router.open(.musicArtist(id: channelId, name: artist))
                        }
                    } label: {
                        Text(artist)
                            .font(.body)
                            .lineLimit(1)
                            .opacity(0.7)
                    }
                    .buttonStyle(.plain)
                    .disabled(self.song.channelId == nil)
                }
            }
            Spacer(minLength: 8)
            if self.authService.hasPersonalAccount {
                let isLiked = self.player.currentRating == .like
                Button {
                    let videoId = self.song.videoId
                    Task {
                        await self.player.toggleLike()
                        // What the lists know of the song: its menu, Liked Music.
                        guard self.player.currentVideo?.videoId == videoId else { return }
                        SongLikeStatusManager.shared.setCachedStatus(LikeStatus(self.player.currentRating), for: videoId)
                    }
                } label: {
                    Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.pressableSymbol)
                .accessibilityLabel(String(localized: "Like"))
                .accessibilityAddTraits(isLiked ? .isSelected : [])
            }
            // What the Mac's player has under More, from the song's own menu: Dislike, Add to
            // Playlist, Go to Album, Share.
            Menu {
                SongMenuItems(song: MusicPlayback.song(for: self.song), isNowPlaying: true) {
                    self.showsPlaylists = true
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(String(localized: "More"))
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            self.transportButton("backward.fill", label: String(localized: "Previous"), size: 28) {
                self.player.skipBackward()
            }
            Spacer()
            Button {
                self.player.playPause()
            } label: {
                ZStack {
                    if self.player.isPlaybackLoading, !self.pageWantsAttention {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                    } else {
                        Image(systemName: self.player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 44, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 76, height: 76)
                .contentShape(.rect)
            }
            .buttonStyle(.pressableSymbol)
            .accessibilityLabel(self.player.isPlaying ? String(localized: "Pause") : String(localized: "Play"))
            Spacer()
            self.transportButton("forward.fill", label: String(localized: "Next"), size: 28) {
                Task { await self.player.skipForward() }
            }
        }
        .padding(.horizontal, 12)
    }

    private func transportButton(_ systemImage: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 64, height: 64)
                .contentShape(.rect)
        }
        .buttonStyle(.pressableSymbol)
        .accessibilityLabel(label)
    }

    private var bottomBar: some View {
        HStack {
            AirPlayButton()
                .frame(width: 44, height: 44)
            Spacer()
            Button {
                self.showsLyrics = true
            } label: {
                Image(systemName: "quote.bubble")
                    .font(.title3.weight(.medium))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.pressableSymbol)
            .accessibilityLabel(String(localized: "Lyrics"))
            Spacer()
            MusicRepeatButton()
            Spacer()
            SleepTimerButton()
            Spacer()
            Button {
                self.showsQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3.weight(.medium))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.pressableSymbol)
            .accessibilityLabel(String(localized: "Queue"))
        }
        .opacity(0.85)
    }

    /// The cover's colors, blurred, behind everything.
    private var backdrop: some View {
        ZStack {
            Color.black
            RemoteImage(url: self.smallCover, targetSize: CGSize(width: 120, height: 120))
                .scaleEffect(1.5)
                .blur(radius: 70)
                .opacity(0.8)
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - MusicTimeline

/// The song's time line. A view of its own because it reads the player's position, which changes
/// every second: read on the page, it would build the whole page again each time.
private struct MusicTimeline: View {
    @Environment(YouTubePlayerService.self) private var player

    @Binding var scrubPosition: Double?

    var body: some View {
        let position = self.scrubPosition ?? self.player.progress
        VStack(spacing: 2) {
            PlayerScrubber(
                progress: self.player.progress,
                duration: self.player.duration,
                buffered: 0,
                chapters: [],
                segments: [],
                isExpanded: true,
                scrubPosition: self.$scrubPosition
            ) { target in
                self.player.seek(to: target)
            }
            HStack {
                Text(PlaybackTime.text(position))
                Spacer()
                // How much is left is not known before the song's length is.
                Text(verbatim: "−\(PlaybackTime.text(max(self.player.duration - position, 0)))")
                    .opacity(self.player.duration > 0 ? 1 : 0)
                    .accessibilityHidden(self.player.duration <= 0)
            }
            .font(.caption2.weight(.medium))
            .monospacedDigit()
            .opacity(0.6)
        }
    }
}

// MARK: - MusicArtwork

enum MusicArtwork {
    /// The size the page's cover is asked for in, so it is decoded away from the main thread:
    /// larger than any cover there is (`large`), so nothing is lost.
    static let coverSize = CGSize(width: 640, height: 640)

    /// The picture every video has, whatever else it has.
    static func videoPicture(videoId: String) -> URL? {
        URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")
    }

    /// The same cover, bigger; the lists ask for small ones.
    ///
    /// An album's cover is as large as its address says (`=w120-h120`). A music video has a
    /// frame of the video for a cover, cut to size under a signature that fits no other size,
    /// so its large one is the video's own picture, which not every video has: check that it
    /// loads before showing it.
    static func large(_ url: URL?, videoId: String, side: Int = 1000) -> URL? {
        guard let url, let host = url.host else { return url }
        if host.hasSuffix("googleusercontent.com") {
            let address = url.absoluteString
            guard let size = address.range(of: #"=w\d+-h\d+"#, options: .regularExpression) else { return url }
            return URL(string: address.replacingCharacters(in: size, with: "=w\(side)-h\(side)")) ?? url
        }
        if host.hasSuffix("ytimg.com") {
            return URL(string: "https://i.ytimg.com/vi/\(videoId)/hq720.jpg") ?? url
        }
        return url
    }
}

// MARK: - MusicQueueSheet

/// The songs that play next: a tap plays one now, a swipe takes it out, a long press drags it
/// to another place, and the bar shuffles or empties them.
private struct MusicQueueSheet: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(self.player.videoQueue.enumerated()), id: \.element.id) { index, song in
                    Button {
                        self.player.playFromQueue(at: index)
                    } label: {
                        HStack(spacing: 12) {
                            RemoteImage(url: song.thumbnailURL, targetSize: CGSize(width: 44, height: 44))
                                .frame(width: 44, height: 44)
                                .clipShape(.rect(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                if let artist = song.channelName {
                                    Text(artist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    self.player.removeFromQueue(atOffsets: offsets)
                }
                .onMove { source, destination in
                    self.player.moveInQueue(fromOffsets: source, toOffset: destination)
                }
            }
            .overlay {
                if self.player.videoQueue.isEmpty {
                    ContentUnavailableView(String(localized: "Nothing queued"), systemImage: "list.bullet")
                }
            }
            .navigationTitle(String(localized: "Up Next"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if self.player.videoQueue.count > 1 {
                        Button(String(localized: "Shuffle"), systemImage: "shuffle") {
                            withAnimation(.snappy(duration: 0.3)) {
                                self.player.videoQueue.shuffle()
                            }
                        }
                    }
                    if !self.player.videoQueue.isEmpty {
                        Button(String(localized: "Clear Queue"), systemImage: "trash") {
                            self.player.clearQueue()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.dismiss()
                    }
                }
            }
        }
    }
}
