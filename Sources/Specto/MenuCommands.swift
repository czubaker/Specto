import SwiftUI

// Menus with `Commands` of their own rather than inside `SpectoApp.body`: a menu's contents are
// built where they are written, so a player's volume or track read there builds the main window
// and its view models again at each change.

// MARK: - PlaybackCommands

/// The Playback menu, routed to whichever player is active (the YouTube video player when it
/// played last, music otherwise).
struct PlaybackCommands: Commands {
    let playerService: PlayerService
    let youtubePlayerService: YouTubePlayerService
    let arbiter: PlaybackArbiter
    let settings: SettingsManager
    let textInputFocusState: TextInputFocusState
    @Binding var videoVolumeBeforeMute: Double?

    var body: some Commands {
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
                if self.arbiter.routesMediaKeysToVideo {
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
                if self.arbiter.routesMediaKeysToVideo {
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
            MuteMenuItem(commands: self)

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
    }

    /// Plays or pauses the routed player: the Playback menu's Play/Pause and
    /// Space over a track list.
    func performPlayPause() {
        if self.arbiter.routesMediaKeysToVideo {
            self.youtubePlayerService.playPause()
        } else {
            Task {
                await self.playerService.playPause()
            }
        }
    }

    var shouldDisablePlaybackCommand: Bool {
        !self.arbiter.routesMediaKeysToVideo
            && self.playerService.currentTrack == nil
            && self.playerService.pendingPlayVideoId == nil
    }

    /// Whether the currently routed player (video or music) is playing.
    private var activePlayerIsPlaying: Bool {
        if self.arbiter.routesMediaKeysToVideo {
            self.youtubePlayerService.isPlaying
        } else {
            self.playerService.isPlaying
        }
    }

    private func playbackShortcut(_ key: KeyEquivalent, modifiers: EventModifiers) -> KeyboardShortcut? {
        guard !self.textInputFocusState.isFocused else { return nil }
        return KeyboardShortcut(key, modifiers: modifiers)
    }

    private var shouldDisableTrackNavigationCommands: Bool {
        !self.arbiter.routesMediaKeysToVideo && self.playerService.currentEpisode != nil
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

    // MARK: Volume

    /// Volume Up and Volume Down: the video's volume while a video is what plays, else
    /// YouTube Music's.
    private func changeVolume(by step: Double) {
        guard self.arbiter.routesMediaKeysToVideo else {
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

    /// Whether the player the volume commands go to is silent.
    fileprivate var activePlayerIsMuted: Bool {
        self.arbiter.routesMediaKeysToVideo ? self.youtubePlayerService.volume == 0 : self.playerService.isMuted
    }

    fileprivate func toggleMute() {
        if self.arbiter.routesMediaKeysToVideo {
            self.toggleVideoMute()
        } else {
            Task {
                await self.playerService.toggleMute()
            }
        }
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

// MARK: - MuteMenuItem

/// A view of its own, since a dragged slider changes the volume it reads many times a second.
private struct MuteMenuItem: View {
    let commands: PlaybackCommands

    var body: some View {
        Button(self.commands.activePlayerIsMuted ? String(localized: "Unmute") : String(localized: "Mute")) {
            self.commands.toggleMute()
        }
    }
}

// MARK: - ViewMenuCommands

/// The View menu's zoom and navigation commands. Navigation takes the place of the sidebar
/// toggle, and each item routes to the active source's equivalent tab.
struct ViewMenuCommands: Commands {
    let youtubePlayer: YouTubePlayerService
    let authService: AuthService
    @Bindable var settings: SettingsManager
    @Binding var navigationSelection: NavigationItem?
    @Binding var youtubeNavigationSelection: YouTubeNavigationItem?
    let refresh: () -> Void
    let search: () -> Void
    let showCommandBar: () -> Void

    var body: some Commands {
        YouTubeGridZoomCommands(
            isGridOnScreen: YouTubeGridZoom.isGridOnScreen(selection: self.youtubeNavigationSelection),
            zoom: self.settings.youtubeGridZoom
        )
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
            Button(String(localized: "Refresh"), action: self.refresh)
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
                AppSourceSwitch.toggle(youtubePlayer: self.youtubePlayer)
            }
            .keyboardShortcut("y", modifiers: [.command, .shift])
            .disabled(self.settings.appMode != .both)

            Divider()

            // Search - ⌘F
            Button(String(localized: "Search"), action: self.search)
                .keyboardShortcut("f", modifiers: .command)

            // Command Bar - ⌘K
            if PlatformCapabilities.supportsCommandBar(usesLegacyMacOS15UI: self.settings.useLegacyMacOS15UI) {
                Button(String(localized: "Command Bar"), action: self.showCommandBar)
                    .keyboardShortcut("k", modifiers: .command)
                    // It answers about YouTube Music, for an account: the main
                    // window opens it nowhere else (`supportsCommandBarUI`).
                    .disabled(self.settings.appSource != .music || !self.authService.hasPersonalAccount)
            }

            Divider()

            SystemPictureInPictureButton(player: self.youtubePlayer)

            Toggle(String(localized: "Float on Top"), isOn: self.$settings.keepYouTubeVideoOnTop)
                .disabled(!YouTubeVideoWindowLevelPolicy.canToggleFloatOnTop(
                    isFloating: self.youtubePlayer.surfaceLocation == .floating,
                    isFullscreenOrTransitioning: self.youtubePlayer.isWindowFullscreen
                ))

            Divider()

            Picker(String(localized: "Appearance"), selection: self.$settings.appearance) {
                ForEach(AppAppearance.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.menu)
        }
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
}

// MARK: - CheckForUpdatesMenuItem

struct CheckForUpdatesMenuItem: View {
    let updaterService: UpdaterService

    var body: some View {
        Button(String(localized: "Check for Updates...")) {
            self.updaterService.checkForUpdates()
        }
        .disabled(!self.updaterService.canCheckForUpdates)
    }
}
