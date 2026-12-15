import SwiftUI

// MARK: - RefreshableScrollView

/// A page that scrolls and is pulled down to refresh, and is back where it was afterwards.
///
/// When the spinner goes, the system slides the page back up, a frame at a time over a third
/// of a second, and it drops the slide if the page's height changes meanwhile. A page of lazy
/// stacks changes its height at that very moment: the height is an estimate from the rows on
/// screen, and the spinner going moves the rows. The new feed coming in changes it as well.
/// The page then stayed a spinner's height lower than it began, with an empty band on top.
///
/// So the content keeps the height it had when the pull began until the page is back in place.
///
/// The page also refreshes when the iPad's account menu asks the page on screen to
/// (`PageRefreshRequests`), once at a time with the pull.
struct RefreshableScrollView<Content: View>: View {
    private let refresh: @MainActor () async -> Void
    private let content: Content

    @State private var hold = HeightHold()
    @State private var requests = PageRefreshRequests.shared
    /// Between appearing and disappearing: the tab on screen, with no page pushed over it.
    @State private var isOnScreen = false
    @State private var isPulling = false

    init(refresh: @escaping @MainActor () async -> Void, @ViewBuilder content: () -> Content) {
        self.refresh = refresh
        self.content = content()
    }

    var body: some View {
        ScrollView {
            HeldHeight(hold: self.hold, content: self.content)
        }
        .refreshable {
            // One refresh at a time: a pull while Refresh runs doesn't start another.
            let requests = PageRefreshRequests.shared
            guard !self.isPulling, !requests.isRequestedRefreshRunning else { return }
            self.isPulling = true
            requests.runningPulls += 1
            self.hold.begin()
            // A refresh that changes what the page's owner draws has this view made anew, and
            // that cancels the task the pull runs in, with the requests in it. The refresh has
            // a task of its own.
            await Task { await self.refresh() }.value
            self.hold.end()
            requests.runningPulls -= 1
            self.isPulling = false
        }
        .onAppear {
            guard !self.isOnScreen else { return }
            self.isOnScreen = true
            PageRefreshRequests.shared.pagesOnScreen += 1
        }
        .onDisappear {
            guard self.isOnScreen else { return }
            self.isOnScreen = false
            PageRefreshRequests.shared.pagesOnScreen -= 1
        }
        .onChange(of: self.requests.count) {
            // A request comes only while no refresh runs (`PageRefreshRequests.request`).
            let requests = PageRefreshRequests.shared
            guard self.isOnScreen, !requests.isRequestedRefreshRunning else { return }
            requests.isRequestedRefreshRunning = true
            #if DEBUG
                DiagnosticsLogger.ui.info("Test run: the page on screen refreshes")
            #endif
            Task {
                await self.refresh()
                requests.isRequestedRefreshRunning = false
            }
        }
    }
}

// MARK: - HeldHeight

/// The content, at the height that is held for it. A view of its own, so that holding and
/// letting go draws this again and not the scroll view: that too would cancel the refresh.
private struct HeldHeight<Content: View>: View {
    let hold: HeightHold
    let content: Content

    var body: some View {
        self.content
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { height in
                self.hold.contentHeight = height
            }
            .frame(height: self.hold.height, alignment: .top)
    }
}

// MARK: - HeightHold

@MainActor
@Observable
private final class HeightHold {
    /// The height the content is kept at; nil leaves it as tall as it is.
    private(set) var height: CGFloat?
    /// How tall the content is by itself.
    @ObservationIgnored var contentHeight: CGFloat = 0
    @ObservationIgnored private var release: Task<Void, Never>?

    /// Long enough for the page to have slid back.
    private static let slideTime: Duration = .milliseconds(600)

    func begin() {
        self.release?.cancel()
        self.height = self.contentHeight > 0 ? self.contentHeight : nil
    }

    func end() {
        self.release?.cancel()
        self.release = Task {
            guard await (try? Task.sleep(for: Self.slideTime)) != nil else { return }
            self.height = nil
        }
    }
}
