import SwiftUI
import UIKit

// MARK: - PageRefreshRequests

/// Requests to refresh the page on screen, from the iPad's account menu (Refresh), as the
/// Mac's pages answer `YouTubePageRefresh`. Each page that is pulled to refresh runs that same
/// refresh when a request comes while it is the page on screen (`RefreshableScrollView`).
/// Nothing on the iPhone makes one.
@MainActor
@Observable
final class PageRefreshRequests {
    static let shared = PageRefreshRequests()

    /// Bumped by each request a page is to answer.
    private(set) var count = 0

    /// How many pages that refresh are on screen (`RefreshableScrollView`): with none, the
    /// account menu's Refresh is off, as the Mac's is on a page that can't refresh.
    var pagesOnScreen = 0

    /// Whether a refresh a request started is still running. Kept here, not in the page: a
    /// refresh can have the page made anew before it ends (`RefreshableScrollView`).
    @ObservationIgnored var isRequestedRefreshRunning = false

    /// Pulls to refresh running now, on any page.
    @ObservationIgnored var runningPulls = 0

    /// Asks the page on screen to refresh, unless a refresh is running already. While anything
    /// covers the pages (the video's page, a sheet, a popover), nothing does: the page under it
    /// isn't the one on screen.
    func request() {
        guard !self.isRequestedRefreshRunning, self.runningPulls == 0, Self.arePagesUncovered else { return }
        self.count += 1
    }

    /// Whether nothing is presented over the window's pages, or only something on its way out,
    /// such as the menu the request came from.
    private static var arePagesUncovered: Bool {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let root = windows.first(where: \.isKeyWindow)?.rootViewController else { return false }
        guard let presented = root.presentedViewController else { return true }
        return presented.isBeingDismissed
    }
}
