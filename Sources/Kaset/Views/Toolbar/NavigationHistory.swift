import AppKit
import SwiftUI

// MARK: - NavigationHistory

/// The window's Back and Forward, for the toolbar's buttons, View → Back and
/// Forward (⌘[ and ⌘]), and the trackpad's page swipes.
///
/// **Back** goes back from the pushed page on screen. Every pushed page
/// carries an anchor view (`navigationSwipeBackTarget(_:)` adds it). SwiftUI
/// detaches a covered page's views from the window, so the anchors in a
/// window are the pages on top, and the one attached last is the page just
/// shown. A section's root page has none, so Back dims there.
///
/// **Forward** opens again what Back closed: Back keeps a step for each page
/// it pops (or All Episodes it closes), newest last. A step goes stale when
/// the stack moves somewhere else, so any new navigation (a page pushed, a
/// tab picked, a stack popped to its root) clears Forward, as in a browser.
/// The main window clears it when the section or the source changes.
///
/// It also keeps each section's last path, which Search uses to put the page
/// it covered back (`takePendingRestore(for:as:)`).
///
/// A shared object rather than an environment value, like
/// ``YouTubePageRefresh``: the toolbar sits outside the sections' stacks,
/// so it can't read their environment.
@MainActor
@Observable
final class NavigationHistory {
    static let shared = NavigationHistory()

    private struct WeakAnchor {
        weak var view: NavigationBackAnchorView?
    }

    /// Anchors in a window, in the order they were attached.
    @ObservationIgnored private var anchors: [WeakAnchor] = []

    /// What Forward opens, the next step last.
    @ObservationIgnored private var forwardSteps: [NavigationForwardStep] = []

    /// Bumped by every change to a stack's path. A step for a page pushed by
    /// a flag (All Episodes) holds while it stays the same.
    @ObservationIgnored private(set) var pathGeneration = 0

    /// Each section's path when it last changed, for Search's way back.
    @ObservationIgnored private var lastPaths: [NavigationStackKey: Any] = [:]
    /// A path for a section's stack to take when it next appears.
    @ObservationIgnored private var pendingRestore: (key: NavigationStackKey, path: Any)?

    private(set) var canGoBack = false
    private(set) var canGoForward = false

    // MARK: Back

    /// Called when an anchor joins or leaves a window.
    func anchorDidMove(_ view: NavigationBackAnchorView) {
        self.anchors.removeAll { $0.view == nil || $0.view === view }
        if view.window != nil {
            self.anchors.append(WeakAnchor(view: view))
        }
        self.updateCanGoBack()
        // A page pushed by a flag joins without a path change.
        self.revalidateForward()
    }

    /// Goes back from the page on top: the toolbar's Back and ⌘[.
    func goBack() {
        guard let action = self.currentAction else { return }
        self.goBack(with: action)
    }

    /// Goes back with a page's action, keeping how to come forward again.
    /// The trackpad swipe calls it with the page under the pointer.
    func goBack(with action: NavigationSwipeBackAction) {
        guard action.canGoBack() else { return }
        let step: NavigationForwardStep?
        if let goBackReturningForward = action.goBackReturningForward {
            step = goBackReturningForward()
        } else {
            action.goBack()
            step = action.goForward.map { goForward in
                let generation = self.pathGeneration
                let canGoBack = action.canGoBack
                return NavigationForwardStep(
                    isCurrent: { [weak self] in self?.pathGeneration == generation && !canGoBack() },
                    goForward: goForward
                )
            }
        }
        if let step {
            self.forwardSteps.append(step)
        } else {
            // A page Forward can't bring back: what's ahead of it would skip
            // a level.
            self.forwardSteps.removeAll()
        }
        self.updateCanGoForward()
    }

    private var currentAction: NavigationSwipeBackAction? {
        self.anchors.last { $0.view?.window != nil }?.view?.action
    }

    /// Only pushed pages carry an anchor, so one in a window means there's a
    /// page to go back from. Not `canGoBack()`: a page pushed by a
    /// `NavigationLink` joins the window before the stack's path takes it.
    private func updateCanGoBack() {
        self.anchors.removeAll { $0.view?.window == nil }
        let canGoBack = !self.anchors.isEmpty
        if canGoBack != self.canGoBack {
            self.canGoBack = canGoBack
            // A root page's refresh counts only while no pushed page covers it.
            MusicPageRefresh.shared.update()
        }
    }

    // MARK: Forward

    /// Opens what Back last closed, if the window still shows where Back
    /// left it.
    func goForward() {
        guard let step = self.forwardSteps.last, step.isCurrent() else {
            self.clearForward()
            return
        }
        self.forwardSteps.removeLast()
        step.goForward()
        self.updateCanGoForward()
    }

    /// Forgets what Forward would open: the section or the source changed.
    func clearForward() {
        self.forwardSteps.removeAll()
        self.updateCanGoForward()
    }

    /// A stack's path changed: a page pushed or popped, by Back, Forward, or
    /// anything else. Anything but Back and Forward leaves the next step
    /// stale, which clears Forward.
    func stackPathDidChange() {
        self.pathGeneration &+= 1
        self.revalidateForward()
    }

    /// Clears Forward once its next step no longer matches the window.
    func revalidateForward() {
        if let step = self.forwardSteps.last, !step.isCurrent() {
            self.forwardSteps.removeAll()
        }
        self.updateCanGoForward()
    }

    private func updateCanGoForward() {
        let canGoForward = !self.forwardSteps.isEmpty
        if canGoForward != self.canGoForward {
            self.canGoForward = canGoForward
        }
    }

    // MARK: Search's Way Back

    /// Notes a section's path as it changes.
    func notePath(_ path: some Equatable, for key: NavigationStackKey) {
        self.lastPaths[key] = path
    }

    /// The section's path when it was last on screen.
    func lastPath<Path>(for key: NavigationStackKey, as _: Path.Type) -> Path? {
        self.lastPaths[key] as? Path
    }

    /// Has the section's stack take `path` when it next appears.
    func setPendingRestore(_ path: some Equatable, for key: NavigationStackKey) {
        self.pendingRestore = (key, path)
    }

    /// The path the section's stack should take, once.
    func takePendingRestore<Path>(for key: NavigationStackKey, as _: Path.Type) -> Path? {
        guard let pendingRestore, pendingRestore.key == key, let path = pendingRestore.path as? Path else {
            return nil
        }
        self.pendingRestore = nil
        return path
    }

    /// Drops a path no stack took, once another section is on screen.
    func discardPendingRestore(unlessFor key: NavigationStackKey) {
        if let pendingRestore, pendingRestore.key != key {
            self.pendingRestore = nil
        }
    }
}

// MARK: - NavigationStackKey

/// Names a section's navigation stack, so Search can put its path back.
enum NavigationStackKey: Hashable {
    case music(NavigationItem)
    case youtube(YouTubeNavigationItem)

    /// Whether the stack takes a pending path when it appears. Each music
    /// section has a stack of its own that starts empty; YouTube's sections
    /// share one path, which `YouTubeContentView` empties, or fills with the
    /// pending one, when the section changes.
    var restoresOnAppear: Bool {
        if case .music = self {
            return true
        }
        return false
    }
}

// MARK: - NavigationBackAnchor

/// Tells ``NavigationHistory`` when its page is on screen.
struct NavigationBackAnchor: NSViewRepresentable {
    let action: NavigationSwipeBackAction

    func makeNSView(context _: Context) -> NavigationBackAnchorView {
        let view = NavigationBackAnchorView(frame: .zero)
        view.action = self.action
        return view
    }

    func updateNSView(_ view: NavigationBackAnchorView, context _: Context) {
        view.action = self.action
    }
}

// MARK: - NavigationBackAnchorView

@MainActor
final class NavigationBackAnchorView: NSView {
    var action: NavigationSwipeBackAction?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NavigationHistory.shared.anchorDidMove(self)
    }
}
