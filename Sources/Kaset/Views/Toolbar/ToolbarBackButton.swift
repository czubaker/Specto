import AppKit
import SwiftUI

// MARK: - ToolbarBackNavigation

/// The pushed page on screen, for the toolbar's Back button, which takes the
/// place of the navigation stack's own back button so it stays at the
/// toolbar's leading end whichever section's stack is on screen.
///
/// Every pushed page carries an anchor view (`navigationSwipeBackTarget(_:)`
/// adds it). SwiftUI detaches a covered page's views from the window, so the
/// anchors in a window are the pages on top, and the one attached last is the
/// page just shown. A section's root page has none, so Back dims there.
///
/// A shared object rather than an environment value, like
/// ``YouTubePageRefresh``: the toolbar sits outside the sections' stacks,
/// so it can't read their environment.
@MainActor
@Observable
final class ToolbarBackNavigation {
    static let shared = ToolbarBackNavigation()

    private struct WeakAnchor {
        weak var view: NavigationBackAnchorView?
    }

    /// Anchors in a window, in the order they were attached.
    @ObservationIgnored private var anchors: [WeakAnchor] = []

    private(set) var canGoBack = false

    /// Called when an anchor joins or leaves a window.
    func anchorDidMove(_ view: NavigationBackAnchorView) {
        self.anchors.removeAll { $0.view == nil || $0.view === view }
        if view.window != nil {
            self.anchors.append(WeakAnchor(view: view))
        }
        self.update()
    }

    func goBack() {
        guard let action = self.currentAction, action.canGoBack() else { return }
        action.goBack()
    }

    private var currentAction: NavigationSwipeBackAction? {
        self.anchors.last { $0.view?.window != nil }?.view?.action
    }

    /// Only pushed pages carry an anchor, so one in a window means there's a
    /// page to go back from. Not `canGoBack()`: a page pushed by a
    /// `NavigationLink` joins the window before the stack's path takes it.
    private func update() {
        self.anchors.removeAll { $0.view?.window == nil }
        let canGoBack = !self.anchors.isEmpty
        if canGoBack != self.canGoBack {
            self.canGoBack = canGoBack
        }
    }
}

// MARK: - NavigationBackAnchor

/// Tells ``ToolbarBackNavigation`` when its page is on screen.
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
        ToolbarBackNavigation.shared.anchorDidMove(self)
    }
}

// MARK: - ToolbarBackButton

/// Back, as in Finder: dimmed on a section's root page.
struct ToolbarBackButton: View {
    @State private var navigation = ToolbarBackNavigation.shared

    var body: some View {
        Button {
            self.navigation.goBack()
        } label: {
            Label(String(localized: "Back"), systemImage: "chevron.backward")
        }
        .help(String(localized: "Back"))
        .disabled(!self.navigation.canGoBack)
    }
}
