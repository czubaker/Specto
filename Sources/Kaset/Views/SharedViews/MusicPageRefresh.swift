import AppKit
import SwiftUI

// MARK: - MusicPageRefresh

/// Refreshes the YouTube Music page on screen, from View → Refresh (⇧⌘R) and
/// the account menu's Refresh, as ``YouTubePageRefresh`` does on YouTube.
/// Pages offer their refresh with `musicPageRefreshable(_:)`; there's no
/// pull to refresh.
///
/// The page on screen is the pushed page on top when there is one, and the
/// section's root page otherwise. Each refreshable page carries an anchor
/// view; SwiftUI detaches a covered page's views from the window, so a
/// pushed page's anchor in a window is the page on top. A root page's
/// refresh sits outside its section's stack and stays in the window, so it
/// counts only while no pushed page is on screen (``NavigationHistory``'s
/// Back says whether one is).
@MainActor
@Observable
final class MusicPageRefresh {
    static let shared = MusicPageRefresh()

    private struct WeakAnchor {
        weak var view: MusicPageRefreshAnchorView?
    }

    /// Anchors in a window, in the order they joined it.
    @ObservationIgnored private var anchors: [WeakAnchor] = []

    /// Whether the page on screen has a refresh.
    private(set) var canRefresh = false

    /// Refreshes the page on screen, unless its refresh is still running.
    func request() {
        self.target?.refresh()
    }

    /// Called when an anchor joins or leaves a window.
    func anchorDidMove(_ view: MusicPageRefreshAnchorView) {
        self.anchors.removeAll { $0.view == nil || $0.view === view }
        if view.window != nil {
            self.anchors.append(WeakAnchor(view: view))
        }
        self.update()
    }

    /// Called when a pushed page comes on screen or the last one leaves.
    func update() {
        let canRefresh = self.target != nil
        if canRefresh != self.canRefresh {
            self.canRefresh = canRefresh
        }
    }

    private var target: MusicPageRefreshAnchorView? {
        let onScreen = self.anchors.compactMap(\.view).filter { $0.window != nil }
        let index = Self.targetIndex(
            isPushedPage: onScreen.map(\.isPushedPage),
            isPushedPageOnScreen: NavigationHistory.shared.canGoBack
        )
        return index.map { onScreen[$0] }
    }

    /// Which of the refreshable pages in a window to refresh, given whether
    /// each is a pushed page, in the order they joined it: the last pushed
    /// page; with none, the last root page, unless a pushed page without a
    /// refresh of its own covers it.
    nonisolated static func targetIndex(isPushedPage: [Bool], isPushedPageOnScreen: Bool) -> Int? {
        if let index = isPushedPage.lastIndex(of: true) {
            return index
        }
        guard !isPushedPageOnScreen else { return nil }
        return isPushedPage.lastIndex(of: false)
    }
}

// MARK: - View Modifier

extension View {
    /// Lets View → Refresh and the account menu's Refresh run `action` while
    /// this page is the one on screen. Apply it to a section's root page (or
    /// its stack) or to a pushed page.
    func musicPageRefreshable(_ action: @escaping @MainActor () async -> Void) -> some View {
        self.modifier(MusicPageRefreshModifier(action: action))
    }
}

// MARK: - MusicPageRefreshModifier

private struct MusicPageRefreshModifier: ViewModifier {
    let action: @MainActor () async -> Void

    @Environment(\.isPushedNavigationPage) private var isPushedPage

    func body(content: Content) -> some View {
        content
            .background {
                MusicPageRefreshAnchor(isPushedPage: self.isPushedPage, action: self.action)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

// MARK: - MusicPageRefreshAnchor

private struct MusicPageRefreshAnchor: NSViewRepresentable {
    let isPushedPage: Bool
    let action: @MainActor () async -> Void

    func makeNSView(context _: Context) -> MusicPageRefreshAnchorView {
        let view = MusicPageRefreshAnchorView(frame: .zero)
        self.update(view)
        return view
    }

    func updateNSView(_ view: MusicPageRefreshAnchorView, context _: Context) {
        self.update(view)
    }

    private func update(_ view: MusicPageRefreshAnchorView) {
        view.isPushedPage = self.isPushedPage
        view.action = self.action
    }
}

// MARK: - MusicPageRefreshAnchorView

@MainActor
final class MusicPageRefreshAnchorView: NSView {
    var isPushedPage = false
    var action: (@MainActor () async -> Void)?
    private var refreshTask: Task<Void, Never>?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MusicPageRefresh.shared.anchorDidMove(self)
    }

    /// Runs the page's refresh, once at a time.
    func refresh() {
        guard self.refreshTask == nil, let action = self.action else { return }
        self.refreshTask = Task { @MainActor [weak self] in
            await action()
            self?.refreshTask = nil
        }
    }
}
