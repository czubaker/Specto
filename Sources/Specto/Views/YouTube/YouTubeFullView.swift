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

// MARK: - YouTubeFullView

/// Full view for the video on the watch page (ADR-0066): the main window's own
/// full screen, with the video filling it. The rest of the watch page scrolls
/// up from below, the toolbar comes down with the menu bar at the top of the
/// screen, and the player bar sits on the video, fading out with the cursor
/// while the pointer rests. Escape leaves it.
///
/// It used to pop the video out to the floating window and make that window
/// full screen. In a main window that was already full screen, that failed and
/// left the video floating, as Picture in Picture.
@MainActor
@Observable
final class YouTubeFullView {
    static let shared = YouTubeFullView()

    /// Whether the watch page shows its video in full view.
    private(set) var isActive = false

    /// Whether the pointer is at the top of the screen in full view, which
    /// brings the toolbar down.
    private(set) var isToolbarRevealed = false

    /// Whether the window hides its toolbar: in full view, until the pointer
    /// reaches the top of the screen.
    var hidesToolbar: Bool {
        self.isActive && !self.isToolbarRevealed
    }

    /// The window the watch page with the playing video is in.
    @ObservationIgnored private weak var window: NSWindow?
    /// Whether full view put the window in full screen, and so takes it out.
    /// A window the user made full screen stays full screen.
    @ObservationIgnored private var enteredWindowFullScreen = false
    @ObservationIgnored private var windowObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var escapeMonitor: Any?
    @ObservationIgnored private var pointerTask: Task<Void, Never>?

    private init() {}

    /// Whether full view can open: a watch page with the playing video is on
    /// screen.
    var isAvailable: Bool {
        self.window != nil
    }

    /// The watch page showing the playing video, in this window.
    func register(window: NSWindow) {
        guard self.window !== window else { return }
        if self.isActive {
            self.exit()
        }
        self.window = window
    }

    /// The watch page stopped showing the playing video in this window.
    func unregister(window: NSWindow?) {
        guard window == nil || self.window === window else { return }
        if self.isActive {
            self.exit()
        }
        self.window = nil
    }

    func toggle() {
        if self.isActive {
            self.exit()
        } else {
            self.enter()
        }
    }

    func enter() {
        guard !self.isActive, let window = self.window else { return }
        self.isActive = true
        self.isToolbarRevealed = false
        self.observe(window)
        self.installEscapeMonitor()
        self.startWatchingPointer()
        // The scene hides the toolbar until the pointer reaches the top of
        // the screen while full view is on (SpectoApp).
        if window.styleMask.contains(.fullScreen) {
            self.enteredWindowFullScreen = false
        } else {
            self.enteredWindowFullScreen = true
            window.toggleFullScreen(nil)
        }
    }

    func exit() {
        guard self.isActive else { return }
        self.isActive = false
        self.isToolbarRevealed = false
        self.removeEscapeMonitor()
        self.pointerTask?.cancel()
        self.pointerTask = nil
        if self.enteredWindowFullScreen, let window = self.window, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        self.enteredWindowFullScreen = false
        self.stopObserving()
    }

    // MARK: - Window

    private func observe(_ window: NSWindow) {
        self.stopObserving()
        let center = NotificationCenter.default
        self.windowObservers = [
            // Leaving full screen another way (the green button, the View
            // menu) leaves full view too.
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard self.isActive else { return }
                    self.enteredWindowFullScreen = false
                    self.exit()
                }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    self.unregister(window: nil)
                }
            },
        ]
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

    /// Follows the pointer ten times a second while full view is on. AppKit
    /// sends no mouse-moved events over the menu bar, where it ends up.
    private func startWatchingPointer() {
        self.pointerTask?.cancel()
        self.pointerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive, let window = self.window else { return }
                // Only on the window's own screen: a pointer on a display
                // above it is "above the top" too.
                let pointer = NSEvent.mouseLocation
                let distance = window.frame.maxY - pointer.y
                let isOnScreen = window.screen?.frame.contains(pointer) ?? false
                let reveals = isOnScreen
                    && Self.revealsToolbar(distanceFromTop: distance, isRevealed: self.isToolbarRevealed)
                if reveals != self.isToolbarRevealed {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        self.isToolbarRevealed = reveals
                    }
                }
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
