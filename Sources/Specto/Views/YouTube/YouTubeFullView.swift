import AppKit
import Observation
import SwiftUI

// MARK: - YouTubeFullView

/// The Escape key's virtual key code.
private let escapeKeyCode: UInt16 = 53
/// How far from the top of the window the pointer has to be to bring the
/// toolbar down in full view: at the edge, or in the menu bar above it.
private let toolbarRevealDistance: CGFloat = 2
/// How far down the pointer can go with the toolbar shown: its height and a
/// margin, so moving to a tab doesn't hide it.
private let toolbarKeepDistance: CGFloat = 90
/// How long the window can take to go into or out of full screen before full
/// view stops waiting for it and goes by the window's own state.
private let transitionTimeout: Duration = .seconds(3)

// MARK: - YouTubeFullView

/// Full view for the video on the watch page (ADR-0066). It is the main
/// window's full screen: the green button, the View menu, the player bar's full
/// view button, `F` and a double click on the video all turn it on and off.
/// While the window is full screen with a watch page showing the playing video,
/// the page lays out for full view: the video fills the screen, the rest of the
/// page scrolls up from below, and the player bar sits on the video, fading out
/// with the cursor while the pointer rests during playback. The toolbar stays
/// out of the way while the video plays, coming down with the menu bar at the
/// top of the screen, and stays put while it's paused, like the player bar.
/// Escape leaves full screen.
///
/// Full view used to pop the video out and make the floating window full
/// screen. In a main window that was already full screen, that failed and left
/// the video floating, as Picture in Picture.
@MainActor
@Observable
final class YouTubeFullView {
    static let shared = YouTubeFullView()

    /// Whether the window with the watch page is full screen, or on its way
    /// there.
    private(set) var isWindowFullScreen = false

    /// Whether a watch page shows the playing video.
    private(set) var hasWatchPage = false

    /// Whether the watch page lays out for full view: its window is full
    /// screen.
    var isActive: Bool {
        self.hasWatchPage && self.isWindowFullScreen
    }

    /// Whether the pointer is at the top of the screen in full view, which
    /// brings the toolbar down.
    private(set) var isToolbarRevealed = false

    /// The window the watch page with the playing video is in.
    @ObservationIgnored private weak var window: NSWindow?
    /// The watch page that registered last. A page that leaves after another
    /// took its place in the same window doesn't clear the newer one.
    @ObservationIgnored private var page: UUID?
    /// Whether the window is going into or out of full screen.
    @ObservationIgnored private var isInTransition = false
    /// Takes the window as it is if a transition doesn't finish.
    @ObservationIgnored private var transitionWatchdog: Task<Void, Never>?
    /// Whether Escape or the full view button came while the window was still
    /// going into full screen. AppKit ignores a toggle in the middle of a
    /// transition, so the window leaves full screen once it's there.
    @ObservationIgnored private var exitsAfterEntering = false
    /// The player, for whether the video plays.
    @ObservationIgnored private weak var player: YouTubePlayerService?
    @ObservationIgnored private var windowObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var escapeMonitor: Any?
    @ObservationIgnored private var pointerTask: Task<Void, Never>?

    private init() {}

    /// Whether full view can open from the player: a watch page with the
    /// playing video is on screen.
    var isAvailable: Bool {
        self.window != nil
    }

    /// Whether the window hides its toolbar: in full view while the video
    /// plays, until the pointer reaches the top of the screen.
    nonisolated static func hidesToolbar(isActive: Bool, isRevealed: Bool, isVideoPlaying: Bool) -> Bool {
        isActive && isVideoPlaying && !isRevealed
    }

    /// Whether the window is on its way into full screen.
    private var isEnteringFullScreen: Bool {
        self.isInTransition && self.isWindowFullScreen
    }

    /// The watch page `page` shows the playing video in `window`.
    func register(window: NSWindow, player: YouTubePlayerService, page: UUID) {
        self.player = player
        self.page = page
        if self.window !== window {
            // The window full view leaves gets its toolbar back.
            self.showToolbar()
            self.stopObserving()
            self.endTransition()
            self.window = window
            self.isWindowFullScreen = window.styleMask.contains(.fullScreen)
            self.exitsAfterEntering = false
            self.observe(window)
        }
        self.hasWatchPage = true
        self.updateFullView()
    }

    /// The watch page `page` stopped showing the playing video. The window
    /// stays as it is: full screen is the window's, not the page's.
    func unregister(page: UUID) {
        guard self.page == page else { return }
        self.clear()
    }

    private func clear() {
        // A window let go of in the middle of a transition stays observed
        // until the transition ends: AppKit then puts the toolbar back as it
        // was when the transition started, and it's shown again.
        if !self.isInTransition {
            self.stopObserving()
        }
        self.showToolbar()
        self.endTransition()
        self.window = nil
        self.page = nil
        self.hasWatchPage = false
        self.isWindowFullScreen = false
        self.exitsAfterEntering = false
        self.updateFullView()
    }

    /// The full view button, `F` and a double click: the window's full
    /// screen, the same as the green button.
    func toggle() {
        if self.isEnteringFullScreen {
            self.exitsAfterEntering = true
        } else {
            self.window?.toggleFullScreen(nil)
        }
    }

    /// Leaves full screen, or, while the window is still going into it, as
    /// soon as it's there.
    func exit() {
        guard let window = self.window else { return }
        if self.isEnteringFullScreen {
            self.exitsAfterEntering = true
        } else if window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
    }

    /// Starts or stops what full view needs: Escape, and the pointer for the
    /// toolbar.
    private func updateFullView() {
        if self.isActive {
            self.installEscapeMonitor()
            self.startWatchingPointer()
        } else {
            self.removeEscapeMonitor()
            self.pointerTask?.cancel()
            self.pointerTask = nil
            self.isToolbarRevealed = false
            self.showToolbar()
        }
    }

    /// Shows or hides the window's toolbar for full view. AppKit's own
    /// switch: SwiftUI's toolbar visibility, once hidden in a full screen
    /// window, didn't bring the toolbar back.
    ///
    /// Not while the window goes into or out of full screen, when AppKit
    /// moves the toolbar into the window it keeps for it at the top of the
    /// screen. A toolbar hidden during that move, as when a double click on a
    /// playing video opened full view, came back blurred every time after:
    /// its tab titles and symbols, not its glass. `settle(_:)` applies it
    /// once the window is there.
    private func applyToolbarVisibility() {
        guard let toolbar = self.window?.toolbar, !self.isInTransition else { return }
        let hides = Self.hidesToolbar(
            isActive: self.isActive,
            isRevealed: self.isToolbarRevealed,
            isVideoPlaying: self.player?.isPlaying ?? false
        )
        if toolbar.isVisible == hides {
            toolbar.isVisible = !hides
        }
    }

    private func showToolbar() {
        if let toolbar = self.window?.toolbar, !toolbar.isVisible {
            toolbar.isVisible = true
        }
    }

    private func setWindowFullScreen(_ isFullScreen: Bool) {
        guard self.isWindowFullScreen != isFullScreen else { return }
        // Not animated: the page's layout change would make SwiftUI animate the
        // window's size against AppKit's full screen animation, and leaving
        // full screen then crashed with an AppKit layout exception.
        self.isWindowFullScreen = isFullScreen
        self.updateFullView()
    }

    // MARK: - Window

    private enum Transition {
        case willEnter, didEnter, willExit, didExit
    }

    private func observe(_ window: NSWindow) {
        let center = NotificationCenter.default
        let transitions: [(Notification.Name, Transition)] = [
            (NSWindow.willEnterFullScreenNotification, .willEnter),
            (NSWindow.didEnterFullScreenNotification, .didEnter),
            (NSWindow.willExitFullScreenNotification, .willExit),
            (NSWindow.didExitFullScreenNotification, .didExit),
        ]
        self.windowObservers = transitions.map { name, transition in
            center.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    guard let window else { return }
                    self.handle(transition, of: window)
                }
            }
        }
        self.windowObservers.append(
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    if let window, self.window === window {
                        self.clear()
                    }
                    self.stopObserving()
                }
            }
        )
    }

    private func handle(_ transition: Transition, of window: NSWindow) {
        guard self.window === window else {
            // A window let go of in the middle of a transition: shown with
            // its toolbar once the transition ends.
            if transition == .didEnter || transition == .didExit {
                self.stopObserving()
                if let toolbar = window.toolbar, !toolbar.isVisible {
                    toolbar.isVisible = true
                }
            }
            return
        }
        switch transition {
        case .willEnter:
            self.beginTransition(of: window)
            self.setWindowFullScreen(true)
        case .willExit:
            self.beginTransition(of: window)
            self.exitsAfterEntering = false
            self.setWindowFullScreen(false)
        case .didEnter, .didExit:
            self.endTransition()
            self.settle(window)
            if self.exitsAfterEntering {
                self.exitsAfterEntering = false
                if window.styleMask.contains(.fullScreen) {
                    // After AppKit is done with this notification, and only
                    // for this window.
                    Task { @MainActor [weak self, weak window] in
                        guard let self, let window, self.window === window else { return }
                        self.exit()
                    }
                }
            }
        }
    }

    /// Takes the window as it is: where it ended up, not where it was headed.
    private func settle(_ window: NSWindow) {
        self.setWindowFullScreen(window.styleMask.contains(.fullScreen))
        // AppKit puts the toolbar back as it was when the transition started,
        // so a toolbar shown on the way out of full screen while the video
        // played stayed hidden.
        self.applyToolbarVisibility()
    }

    /// AppKit tells only the window's delegate, which is SwiftUI's, when a
    /// full screen transition fails, and no did-enter or did-exit
    /// notification comes. A transition that hasn't finished after a few
    /// seconds goes by the window's own state.
    private func beginTransition(of window: NSWindow) {
        self.isInTransition = true
        self.transitionWatchdog?.cancel()
        self.transitionWatchdog = Task { @MainActor [weak self, weak window] in
            try? await Task.sleep(for: transitionTimeout)
            guard !Task.isCancelled, let self, let window, self.window === window else { return }
            self.isInTransition = false
            self.transitionWatchdog = nil
            // A queued Escape waits for a did-enter that may still come; a
            // window that didn't get to full screen has nothing to leave.
            if !window.styleMask.contains(.fullScreen) {
                self.exitsAfterEntering = false
            }
            self.settle(window)
        }
    }

    private func endTransition() {
        self.isInTransition = false
        self.transitionWatchdog?.cancel()
        self.transitionWatchdog = nil
    }

    private func stopObserving() {
        for observer in self.windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.windowObservers = []
    }

    // MARK: - Toolbar

    /// Whether the toolbar shows, for a pointer `distanceFromTop` points below
    /// the window's top edge (negative above it, in the menu bar).
    nonisolated static func revealsToolbar(distanceFromTop: CGFloat, isRevealed: Bool) -> Bool {
        isRevealed ? distanceFromTop <= toolbarKeepDistance : distanceFromTop <= toolbarRevealDistance
    }

    /// Follows the pointer, and play and pause, ten times a second while full
    /// view is on. AppKit sends no mouse-moved events over the menu bar, where
    /// the pointer ends up.
    private func startWatchingPointer() {
        self.pointerTask?.cancel()
        self.pointerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive, let window = self.window else { return }
                // Only on the window's own screen: a pointer on a display
                // above it is "above the top" too. The pointer's y runs from
                // just above the screen's bottom edge to its top edge, which
                // `NSMouseInRect` counts in and `CGRect.contains` leaves out.
                let pointer = NSEvent.mouseLocation
                let distance = window.frame.maxY - pointer.y
                let isOnScreen = window.screen.map { NSMouseInRect(pointer, $0.frame, false) } ?? false
                let reveals = isOnScreen
                    && Self.revealsToolbar(distanceFromTop: distance, isRevealed: self.isToolbarRevealed)
                if reveals != self.isToolbarRevealed {
                    self.isToolbarRevealed = reveals
                }
                // Also follows play and pause: paused, the toolbar stays.
                self.applyToolbarVisibility()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: - Escape

    private func installEscapeMonitor() {
        guard self.escapeMonitor == nil else { return }
        self.escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let windowNumber = event.windowNumber
            let handled = MainActor.assumeIsolated {
                self.handleKeyDown(keyCode: keyCode, windowNumber: windowNumber)
            }
            return handled ? nil : event
        }
    }

    /// Leaves full view on Escape in its window; true when it did.
    private func handleKeyDown(keyCode: UInt16, windowNumber: Int) -> Bool {
        guard self.isActive,
              let window = self.window,
              window.windowNumber == windowNumber,
              Self.exitsFullView(keyCode: keyCode, isEditingText: Self.isEditingText(in: window))
        else { return false }
        self.exit()
        return true
    }

    private func removeEscapeMonitor() {
        if let monitor = self.escapeMonitor {
            NSEvent.removeMonitor(monitor)
        }
        self.escapeMonitor = nil
    }

    /// Whether a key press leaves full view: Escape, unless a text field has
    /// it (a comment being written keeps its own Escape).
    nonisolated static func exitsFullView(keyCode: UInt16, isEditingText: Bool) -> Bool {
        keyCode == escapeKeyCode && !isEditingText
    }

    private static func isEditingText(in window: NSWindow?) -> Bool {
        guard let textView = window?.firstResponder as? NSTextView else { return false }
        return textView.isEditable
    }
}

// MARK: - HostWindowReader

/// Reports the window a view is in, and again when it moves to another.
struct HostWindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context _: Context) -> NSView {
        let view = HostWindowReaderView()
        view.onChange = self.onChange
        return view
    }

    func updateNSView(_ nsView: NSView, context _: Context) {
        (nsView as? HostWindowReaderView)?.onChange = self.onChange
    }
}

// MARK: - HostWindowReaderView

private final class HostWindowReaderView: NSView {
    var onChange: ((NSWindow?) -> Void)?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let window = self.window
        // Not during SwiftUI's update of the view that reads it.
        Task { @MainActor [weak self] in
            self?.onChange?(window)
        }
    }
}
