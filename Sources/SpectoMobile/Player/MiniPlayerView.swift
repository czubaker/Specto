import SwiftUI

/// The video that keeps playing over the tab bar after the user leaves its page: a small live
/// picture, the title, and Play/Pause and Close. Tapping it goes back to the video's page.
struct MiniPlayerView: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    @State private var cookieChoice = CookieChoice.shared
    @State private var geometry = MiniPlayerGeometry.shared

    @State private var pageChoice = PlayerPageChoice.shared

    /// What has the music player's page shows its cover, square; a video shows itself.
    private var isSong: Bool {
        self.pageChoice.page(for: self.player.currentVideo?.videoId) == .music
    }

    /// The cover the lists show, or the video's own picture for what came without one.
    private var coverURL: URL? {
        guard let video = self.player.currentVideo else { return nil }
        return video.thumbnailURL ?? MusicArtwork.videoPicture(videoId: video.videoId)
    }

    /// How much of the video has played, from 0 to 1; 0 while the player has no numbers yet.
    private var playedFraction: CGFloat {
        let fraction = self.player.progress / self.player.duration
        return fraction.isFinite ? min(max(fraction, 0), 1) : 0
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                self.player.requestPopIn()
            } label: {
                HStack(spacing: 10) {
                    Color.black
                        .aspectRatio(self.isSong ? 1 : 16 / 9, contentMode: .fit)
                        .overlay {
                            GeometryReader { slot in
                                // The video's view at the size it has on its page, shrunk as a
                                // picture. Put away from the page it arrives here laid out
                                // exactly as it left, so nothing in it is drawn anew at the
                                // moment it lands; at its real small size the web player laid
                                // its page out again, and the picture blinked.
                                let full = self.geometry.videoSize
                                // While the bar brings the mini player in or takes it away
                                // there may be less room than its buttons need, and what is
                                // left for the picture is then less than nothing.
                                let width = max(slot.size.width, 0)
                                let height = max(slot.size.height, 0)
                                YouTubeWatchSurfaceView(location: .floating)
                                    .frame(width: full.width, height: full.height)
                                    .scaleEffect(min(width / full.width, height / full.height))
                                    .frame(width: width, height: height)
                                    // Taps belong to the mini player, not to YouTube's controls.
                                    .allowsHitTesting(false)
                            }
                        }
                        // Where the page sends its video when it is put away.
                        .background {
                            MiniPlayerPictureMark()
                        }
                        .overlay {
                            // Music shows the cover; the video goes on underneath it.
                            if self.isSong || self.player.isPlaybackLoading {
                                RemoteImage(url: self.coverURL, targetSize: CGSize(width: 72, height: 72))
                            }
                        }
                        .clipShape(.rect(cornerRadius: 6))
                        // An empty place while the video is still on its page, which it flies
                        // into from there, rather than a black box waiting for it.
                        .opacity(self.player.surfaceLocation == .floating ? 1 : 0)
                        .frame(height: self.placement == .inline ? 28 : 36)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(self.player.currentVideo?.title ?? "")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .contentTransition(.opacity)
                        if self.placement != .inline, let channel = self.player.currentChannel?.name ?? self.player.currentVideo?.channelName {
                            Text(channel)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .contentTransition(.opacity)
                        }
                    }
                    // The next song's name fades in over the last one's.
                    .animation(.smooth(duration: 0.3), value: self.player.currentVideo?.videoId)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(self.player.currentVideo?.title ?? String(localized: "Mini Player"))
            .accessibilityHint(String(localized: "Now Playing"))

            Button {
                HapticService.playback()
                if self.cookieChoice.isWaiting {
                    // YouTube holds the video until its cookie question is answered, and the
                    // way to the question is on the video's page.
                    self.player.requestPopIn()
                } else {
                    self.player.playPause()
                }
            } label: {
                Image(systemName: self.player.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.pressableSymbol)
            .accessibilityLabel(self.player.isPlaying ? String(localized: "Pause") : String(localized: "Play"))

            if !self.player.videoQueue.isEmpty {
                Button {
                    Task { await self.player.skipForward() }
                } label: {
                    Image(systemName: "forward.end.fill")
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.pressableSymbol)
                .accessibilityLabel(String(localized: "Next"))
            }

            Button {
                self.player.stop()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.pressableSymbol)
            .accessibilityLabel(String(localized: "Close"))
        }
        .padding(.horizontal, 12)
        .overlay(alignment: .bottom) {
            // How far the video is, along the bottom edge.
            if self.player.duration > 0, self.placement != .inline {
                GeometryReader { proxy in
                    Capsule()
                        .fill(PackageResourceLookup.brandAccent)
                        .frame(width: max(proxy.size.width, 0) * self.playedFraction, height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .padding(.horizontal, 18)
                .allowsHitTesting(false)
            }
        }
    }
}
