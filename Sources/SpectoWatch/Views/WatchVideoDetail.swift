import SwiftUI
import WatchKit

/// A video on the Watch: what it is, and playing it here or on the iPhone.
struct WatchVideoDetail: View {
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchRouter.self) private var router
    @Environment(PhoneLink.self) private var phone
    @Environment(AuthService.self) private var authService

    let video: YouTubeVideo

    /// What the iPhone said to Play on iPhone, or `nil` while waiting for it.
    @State private var phoneAnswer: PhoneLink.PlayAnswer?
    @State private var asksPhone = false
    @State private var actions = YouTubeVideoActions.shared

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

                if self.leadsWithPhone {
                    // Play failed here and the iPhone can still play it: why, then Play on
                    // iPhone first, with Play behind it for another try.
                    self.playbackNote
                    self.phoneButton(isProminent: true)
                    self.playButton(isProminent: false)
                } else {
                    self.playButton(isProminent: true)
                    self.playbackNote
                    self.phoneButton(isProminent: false)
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

    /// Whether the video failed to play here in a way the iPhone can still play it
    /// (`WatchPlayer.suggestsPhone(after:)`).
    private var leadsWithPhone: Bool {
        guard self.isCurrent, case let .failed(_, suggestsPhone) = self.player.state else { return false }
        return suggestsPhone
    }

    @ViewBuilder
    private func playButton(isProminent: Bool) -> some View {
        let button = Button {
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
        .disabled(self.isCurrent && self.player.state == .loading)
        if isProminent {
            button.buttonStyle(.glassProminent)
        } else {
            button
        }
    }

    @ViewBuilder
    private func phoneButton(isProminent: Bool) -> some View {
        let button = Button {
            self.playOnPhone()
        } label: {
            Label(String(localized: "Play on iPhone"), systemImage: "iphone")
        }
        .disabled(self.asksPhone)
        if isProminent {
            button.buttonStyle(.glassProminent)
        } else {
            button
        }
        if let note = self.phoneNote {
            Text(note)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    /// What became of Play on iPhone, as the iPhone told it.
    private var phoneNote: String? {
        if self.asksPhone {
            return String(localized: "Asking your iPhone…")
        }
        return switch self.phoneAnswer {
        case .outcome(.playing): String(localized: "Playing on your iPhone.")
        case .outcome(.waiting):
            String(localized: "Your iPhone couldn't start it in the background. It will play when you open Specto on your iPhone.")
        case .outcome(.failed): String(localized: "Your iPhone couldn't play it. Specto on your iPhone shows why.")
        case .delivered: String(localized: "Sent to your iPhone.")
        case .unreachable: String(localized: "Can't reach your iPhone. Keep it nearby, open Specto on it, and try again.")
        case nil: nil
        }
    }

    @ViewBuilder
    private var playbackNote: some View {
        if self.isCurrent, case let .failed(message, _) = self.player.state {
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func playOnPhone() {
        self.asksPhone = true
        self.phoneAnswer = nil
        Task {
            let answer = await self.phone.playOnPhone(videoID: self.video.videoId)
            // The wrist is told whether anything plays: the note says the rest.
            switch answer {
            case .outcome(.playing), .delivered:
                HapticService.success()
            case .outcome(.waiting), .outcome(.failed), .unreachable:
                HapticService.error()
            }
            self.phoneAnswer = answer
            self.asksPhone = false
        }
    }
}
