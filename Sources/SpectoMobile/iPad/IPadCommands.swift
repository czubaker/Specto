import SwiftUI
import UIKit

// MARK: - IPadCommands

/// The Mac's keyboard commands, in the iPad's menu bar, for a window with the Mac's player bar
/// (`PlayerBarPlace`): the Playback menu and the View menu's navigation, with the Mac's keys
/// (`docs/keyboard-shortcuts.md`). A compact window and the iPhone have none: their tabs aren't
/// the Mac's, so ⌘1–⌘3 would have nowhere to go.
struct IPadCommands: Commands {
    let router: AppRouter
    let player: YouTubePlayerService

    var body: some Commands {
        if Self.hasMenus {
            CommandMenu(String(localized: "Playback")) {
                self.playbackItems
            }
            CommandGroup(replacing: .sidebar) {
                self.navigationItems
            }
            CommandGroup(after: .toolbar) {
                IPadGridZoomCommands(router: self.router)
            }
            // The tour, again, as the Mac's Help menu has it (ADR-0067).
            CommandGroup(after: .help) {
                Button(String(localized: "Specto Tour")) {
                    IPadTour.restart(router: self.router)
                }
            }
        }
    }

    /// The Mac's menus, in a window with the Mac's player bar. It turns wide after launch, once
    /// the window is measured, and the menus follow.
    private static var hasMenus: Bool {
        let hasMenus = PlayerBarPlace.shared.hasPlayerBar
        #if DEBUG
            IPadCommandCheck.noteMenus(hasMenus)
        #endif
        return hasMenus
    }

    private var showsMusic: Bool {
        SettingsManager.shared.showsMusic
    }

    // MARK: Playback

    @ViewBuilder private var playbackItems: some View {
        let hasVideo = self.player.currentVideo != nil
        Button(self.player.isPlaying ? String(localized: "Pause") : String(localized: "Play")) {
            self.player.playPause()
        }
        .keyboardShortcut(Self.playbackShortcut(.space, modifiers: []))
        .disabled(!hasVideo)

        Divider()

        Button(String(localized: "Next")) {
            Task {
                await self.player.skipForward()
            }
        }
        .keyboardShortcut(Self.playbackShortcut(.rightArrow, modifiers: .command))
        .disabled(!hasVideo)

        Button(String(localized: "Previous")) {
            self.player.skipBackward()
        }
        .keyboardShortcut(Self.playbackShortcut(.leftArrow, modifiers: .command))
        .disabled(!hasVideo)

        if self.showsMusic {
            Divider()

            // ⌘R in YouTube Music, as on the Mac; YouTube's ⌘R refreshes the page. The title
            // names the mode it goes to, as the Mac's does.
            Button(Self.repeatTitle(after: MusicRepeat.shared.mode)) {
                MusicRepeat.shared.advance()
            }
            .keyboardShortcut("r", modifiers: .command)
        }
    }

    /// A playback key, except while text is being typed: then Space types a space and ⌘← and
    /// ⌘→ move in the text, as the Mac's `playbackShortcut` leaves them.
    private static func playbackShortcut(_ key: KeyEquivalent, modifiers: EventModifiers) -> KeyboardShortcut? {
        guard !IPadTextInputFocus.shared.isFocused else { return nil }
        return KeyboardShortcut(key, modifiers: modifiers)
    }

    private static func repeatTitle(after mode: MusicRepeat.Mode) -> String {
        switch mode {
        case .off: String(localized: "Repeat All")
        case .all: String(localized: "Repeat One")
        case .one: String(localized: "Repeat Off")
        }
    }

    // MARK: Navigation

    @ViewBuilder private var navigationItems: some View {
        // Back - ⌘[, Forward - ⌘], as in Safari and Finder
        Button(String(localized: "Back")) {
            self.router.goBack()
        }
        .keyboardShortcut("[", modifiers: .command)
        .disabled(!self.router.canGoBack)

        Button(String(localized: "Forward")) {
            self.router.goForward()
        }
        .keyboardShortcut("]", modifiers: .command)
        .disabled(!self.router.canGoForward)

        // Refresh - ⌘R in YouTube, where it isn't Repeat; ⇧⌘R in both
        // (`iPadYouTubeRefreshShortcut` keeps it in YouTube).
        Button(String(localized: "Refresh")) {
            PageRefreshRequests.shared.request()
        }
        .keyboardShortcut("r", modifiers: self.showsMusic ? [.command, .shift] : .command)

        Divider()

        Button(String(localized: "Home")) {
            self.router.go(to: self.showsMusic ? .musicHome : .home)
        }
        .keyboardShortcut("1", modifiers: .command)

        Button(String(localized: "Explore")) {
            self.router.go(to: self.showsMusic ? AppTab(music: .explore) : AppTab(youtube: .explore))
        }
        .keyboardShortcut("2", modifiers: .command)

        // Library: Playlists in YouTube, as on the Mac.
        Button(String(localized: "Library")) {
            self.router.go(to: self.showsMusic ? .musicLibrary : AppTab(youtube: .playlists))
        }
        .keyboardShortcut("3", modifiers: .command)

        Divider()

        Button(IPadSourceSwitch.title(switchingTo: self.showsMusic ? .video : .music)) {
            IPadSourceSwitch.switchSource(router: self.router)
        }
        .keyboardShortcut("y", modifiers: [.command, .shift])

        Divider()

        Button(String(localized: "Search")) {
            self.router.openSearch(self.showsMusic ? .musicSearch : .search)
        }
        .keyboardShortcut("f", modifiers: .command)
    }
}

// MARK: - ⇧⌘R in YouTube

extension View {
    /// ⇧⌘R refreshes in YouTube too, where View → Refresh takes ⌘R (it's Repeat in YouTube
    /// Music), as the Mac's window keeps it (`MainWindow.youtubeRefreshShortcut`).
    func iPadYouTubeRefreshShortcut() -> some View {
        self.background {
            IPadYouTubeRefreshShortcut()
        }
    }
}

// MARK: - IPadYouTubeRefreshShortcut

private struct IPadYouTubeRefreshShortcut: View {
    @State private var place = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared

    var body: some View {
        if self.place.hasPlayerBar, !self.settings.showsMusic {
            Button(String(localized: "Refresh")) {
                PageRefreshRequests.shared.request()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - IPadTextInputFocus

/// Whether text is being typed, so the playback keys leave it alone: the iPad's
/// `TextInputFocusState`, from UIKit's notifications where the Mac's reads AppKit's.
@MainActor
@Observable
final class IPadTextInputFocus {
    static let shared = IPadTextInputFocus()

    private(set) var isFocused = false

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Starts following the text fields and text views of the app. Only the iPad's commands ask.
    func startMonitoring() {
        guard self.observers.isEmpty else { return }
        let changes: [(Notification.Name, Bool)] = [
            (UITextField.textDidBeginEditingNotification, true),
            (UITextField.textDidEndEditingNotification, false),
            (UITextView.textDidBeginEditingNotification, true),
            (UITextView.textDidEndEditingNotification, false),
        ]
        for (name, isFocused) in changes {
            let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isFocused = isFocused
                }
            }
            self.observers.append(observer)
        }
    }
}

// MARK: - IPadCommandCheck

#if DEBUG
    /// `-SpectoCommandCheck <seconds>`: what the View menu's commands do, without a keyboard, in a
    /// wide window on YouTube, that long apart: Back and Forward over a page opened on Home and
    /// one closed by the system's Back, ⌘1–⌘3 and ⌘F. Logs where each leaves the window.
    @MainActor
    enum IPadCommandCheck {
        static func runIfAsked(router: AppRouter) async {
            let seconds = UserDefaults.standard.double(forKey: "SpectoCommandCheck")
            guard seconds > 0 else { return }
            do {
                try await Task.sleep(for: .seconds(seconds))
                guard PlayerBarPlace.shared.hasPlayerBar, !SettingsManager.shared.showsMusic else {
                    DiagnosticsLogger.ui.info("Test run: no command check, the window isn't a wide one on YouTube")
                    return
                }
                let steps: [(String, () -> Void)] = [
                    ("⌘1", { router.go(to: .home) }),
                    ("⌘[ on Home's first page", { router.goBack() }),
                    ("a page opened", { router.open(.explore) }),
                    ("⌘[", { router.goBack() }),
                    ("⌘]", { router.goForward() }),
                    ("⌘] again", { router.goForward() }),
                    ("the system's Back", { router.path(for: .home).wrappedValue = [] }),
                    ("⌘] after it", { router.goForward() }),
                    ("⌘[ then another page opened", {
                        router.goBack()
                        router.open(.playlists)
                    }),
                    ("⌘2", { router.go(to: AppTab(youtube: .explore)) }),
                    ("⌘3", { router.go(to: AppTab(youtube: .playlists)) }),
                    ("⌘F", { router.openSearch(.search) }),
                    ("⌘F again", { router.openSearch(.search) }),
                    ("⌘1 back home", {
                        router.popToRoot(.home)
                        router.go(to: .home)
                    }),
                ]
                for (name, step) in steps {
                    step()
                    Self.log(name, router: router)
                    try await Task.sleep(for: .seconds(seconds))
                }
                DiagnosticsLogger.ui.info("Test run: command check done")
            } catch {
                return
            }
        }

        /// Each time the menu bar's commands are made, with or without the Mac's menus.
        static func noteMenus(_ hasMenus: Bool) {
            guard UserDefaults.standard.double(forKey: "SpectoCommandCheck") > 0 else { return }
            DiagnosticsLogger.ui.info("Test run: menu bar commands made, \(hasMenus ? "with" : "without", privacy: .public) the Mac's menus")
        }

        private static func log(_ step: String, router: AppRouter) {
            let pages = router.path(for: router.selectedTab).wrappedValue.count
            DiagnosticsLogger.ui.info(
                "Test run: \(step, privacy: .public): tab \(String(describing: router.selectedTab), privacy: .public), \(pages) pages, back \(router.canGoBack), forward \(router.canGoForward)"
            )
        }
    }
#endif
