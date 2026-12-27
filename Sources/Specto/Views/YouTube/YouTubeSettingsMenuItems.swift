#if os(macOS)
    import AppKit
#endif
import SwiftUI

// MARK: - YouTubeSettingsMenuItem

/// A player bar button placed in the video settings (gear) menu, as a menu
/// item: a command, a checkmark, or a submenu. The menu disables its items
/// while no video is loaded.
struct YouTubeSettingsMenuItem: View {
    let item: YouTubePlayerBarItem
    let airPlayAnchor: AirPlayPickerAnchor
    let membership: YouTubePlaylistMembership

    @Environment(YouTubePlayerService.self) private var player
    @Bindable private var settings = SettingsManager.shared

    var body: some View {
        let player = self.player
        switch self.item {
        case .like:
            Toggle(isOn: Binding(get: { player.currentRating == .like }, set: { _ in Task { await player.toggleLike() } })) {
                Label(String(localized: "Like"), systemImage: "hand.thumbsup")
            }
        case .dislike:
            Toggle(isOn: Binding(get: { player.currentRating == .dislike }, set: { _ in Task { await player.toggleDislike() } })) {
                Label(String(localized: "Dislike"), systemImage: "hand.thumbsdown")
            }
        case .watchLater:
            Toggle(isOn: Binding(get: { player.isInWatchLater }, set: { _ in Task { await player.toggleWatchLater() } })) {
                Label(String(localized: "Watch Later"), systemImage: "clock")
            }
        case .saveToPlaylist:
            Menu {
                if let video = player.currentVideo {
                    YouTubePlaylistMembershipItems(video: video, membership: self.membership, player: player)
                }
            } label: {
                Label(String(localized: "Save to Playlist"), systemImage: "text.badge.plus")
            }
        case .share:
            #if os(macOS)
                Button {
                    if let url = player.currentVideo?.shareURL {
                        ShareContextMenu.showSharePicker(for: url)
                    }
                } label: {
                    Label(String(localized: "Share…"), systemImage: "square.and.arrow.up")
                }
            #else
                if let url = player.currentVideo?.shareURL {
                    ShareLink(item: url) {
                        Label(String(localized: "Share…"), systemImage: "square.and.arrow.up")
                    }
                }
            #endif
        case .airPlay:
            #if os(macOS)
                Button {
                    player.showAirPlayPicker(at: self.airPlayAnchor.screenPoint)
                } label: {
                    Label(String(localized: "AirPlay…"), systemImage: "airplayvideo")
                }
            #else
                // The system's picker is a button of its own; a menu can't open it.
                EmptyView()
            #endif
        case .fullView:
            Button {
                player.openFullView()
            } label: {
                Label(String(localized: "Full view"), systemImage: "arrow.up.left.and.arrow.down.right")
            }
        case .pictureInPicture:
            #if os(macOS)
                Button {
                    player.togglePictureInPicture()
                } label: {
                    Label(
                        player.surfaceLocation == .floating ? String(localized: "Pop video back into Specto") : String(localized: "Pop Out to a Window"),
                        systemImage: player.surfaceLocation == .floating ? "pip.exit" : "pip.enter"
                    )
                }
                .disabled(player.isWindowFullscreen)
                SystemPictureInPictureButton(player: player)
            #else
                IPadPictureInPictureMenuItem()
            #endif
        #if os(macOS)
            case .floatOnTop:
                Toggle(isOn: self.$settings.keepYouTubeVideoOnTop) {
                    Label(String(localized: "Float on Top"), systemImage: "pin")
                }
                .disabled(!YouTubeVideoWindowLevelPolicy.canToggleFloatOnTop(
                    isFloating: player.surfaceLocation == .floating,
                    isFullscreenOrTransitioning: player.isWindowFullscreen
                ))
        #endif
        case .closeVideo:
            Button {
                player.stop()
            } label: {
                Label(String(localized: "Close Video"), systemImage: "xmark")
            }
        case .queue:
            Toggle(isOn: Binding(get: { player.showsQueue }, set: { player.showsQueue = $0 })) {
                Label(String(localized: "Show Queue"), systemImage: "list.bullet")
            }
        case .sleepTimer:
            Menu {
                SleepTimerMenuContent()
            } label: {
                Label(String(localized: "Sleep Timer"), systemImage: "moon.zzz")
            }
        case .playPause:
            Button {
                player.playPause()
            } label: {
                Label(
                    player.isPlaying ? String(localized: "Pause") : String(localized: "Play"),
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill"
                )
            }
        case .previousVideo, .nextVideo:
            Button {
                if self.item == .nextVideo {
                    Task { await player.skipForward() }
                } else {
                    player.skipBackward()
                }
            } label: {
                Label(self.item.title, systemImage: self.item.systemImage)
            }
        default:
            if let seek = self.item.seek {
                Button {
                    if seek.isForward {
                        player.seekForward(by: Double(seek.seconds))
                    } else {
                        player.seekBackward(by: Double(seek.seconds))
                    }
                } label: {
                    Label(self.item.title, systemImage: self.item.systemImage)
                }
                .disabled(!self.canSeek)
            }
        }
    }

    /// As on the bar: not during an ad, nor in a live stream without DVR.
    private var canSeek: Bool {
        let isLive = self.player.currentVideo?.isLive == true
        return self.player.isDurationKnown && !self.player.isShowingAd && (!isLive || self.player.isLiveSeekable)
    }
}

#if os(macOS)
    /// Enter or Exit Picture in Picture: the system's own window, next to
    /// Specto's pop-out (ADR-0085). In the View menu and the player bar's
    /// video settings.
    struct SystemPictureInPictureButton: View {
        let player: YouTubePlayerService

        var body: some View {
            Button {
                self.player.toggleSystemPictureInPicture()
            } label: {
                Label(
                    YouTubePlayerService.systemPictureInPictureTitle(isActive: self.player.isInSystemPictureInPicture),
                    systemImage: self.player.isInSystemPictureInPicture ? "pip.remove" : "pip"
                )
            }
            .disabled(!self.player.canToggleSystemPictureInPicture)
        }
    }
#endif
