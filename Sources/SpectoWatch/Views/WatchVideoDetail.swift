import SwiftUI
import WatchKit

/// A video on the Watch: what it is, and playing it here or on the iPhone.
struct WatchVideoDetail: View {
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchRouter.self) private var router
    @Environment(PhoneLink.self) private var phone
    @Environment(AuthService.self) private var authService

    let video: YouTubeVideo

    @State private var phoneAnswer: PhoneAnswer?
    @State private var actions = YouTubeVideoActions.shared

    private enum PhoneAnswer {
        case sending
        case playing
        case unreachable
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                WatchVideoCell(video: self.video)
                let facts = [self.video.viewCountText, self.video.publishedText].compactMap(\.self).joined(separator: " · ")
                if !facts.isEmpty {
                    Text(facts)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                self.playButton
                self.playbackNote

                Button {
                    self.playOnPhone()
                } label: {
                    Label(String(localized: "Play on iPhone"), systemImage: "iphone")
                }
                .disabled(self.phoneAnswer == .sending)
                if self.phoneAnswer == .unreachable {
                    Text(String(localized: "Open Specto on your iPhone first."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if self.authService.hasPersonalAccount {
                    Button {
                        Task { await self.actions.saveToWatchLater(self.video) }
                    } label: {
                        Label(String(localized: "Add to Watch Later"), systemImage: "clock")
                    }
                }
                // The Watch has no toasts: what the action answered shows under its button.
                if let toast = self.actions.toast {
                    Label(toast.message, systemImage: toast.isError ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(self.video.channelName ?? "")
        .onChange(of: self.player.state) { oldState, state in
            // Once the sound starts, the system's Now Playing screen is the player.
            if state == .playing, oldState == .loading, self.isCurrent, self.router.path.last == .video(self.video) {
                self.router.showNowPlaying()
            }
        }
        .task {
            if WatchDebugLaunch.autoplays, WatchDebugLaunch.videoId == self.video.videoId, self.player.video == nil {
                self.player.play(self.video)
            }
        }
        .onDisappear {
            if let toast = self.actions.toast {
                self.actions.clearToast(id: toast.id)
            }
        }
    }

    private var isCurrent: Bool {
        self.player.isCurrent(self.video)
    }

    /// Whether this video is loaded in the player and can simply be gone back to.
    private var isLoadedHere: Bool {
        self.isCurrent && (self.player.state == .playing || self.player.state == .paused)
    }

    private var playButton: some View {
        Button {
            HapticService.playback()
            if self.isLoadedHere {
                self.player.resume()
                self.router.showNowPlaying()
            } else {
                self.player.play(self.video)
            }
        } label: {
            if self.isCurrent, self.player.state == .loading {
                ProgressView()
            } else if self.isLoadedHere {
                Label(String(localized: "Now Playing"), systemImage: "waveform")
            } else {
                Label(String(localized: "Play"), systemImage: "play.fill")
            }
        }
        .buttonStyle(.glassProminent)
        .disabled(self.isCurrent && self.player.state == .loading)
    }

    @ViewBuilder
    private var playbackNote: some View {
        if self.isCurrent, case let .failed(reason) = self.player.state {
            Text(reason ?? String(localized: "This video can't be played on Apple Watch."))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func playOnPhone() {
        self.phoneAnswer = .sending
        Task {
            let didPlay = await self.phone.playOnPhone(videoID: self.video.videoId)
            if didPlay {
                HapticService.success()
            } else {
                HapticService.error()
            }
            self.phoneAnswer = didPlay ? .playing : .unreachable
        }
    }
}
