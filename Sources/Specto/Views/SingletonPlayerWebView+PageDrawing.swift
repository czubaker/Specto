import Foundation
import WebKit

// MARK: - Page Drawing

/// In hidden mode YouTube Music's page is a 1×1 view that nobody sees, but WebKit still decodes
/// the video and draws the page for as long as Specto's window is on screen. Hiding the view stops
/// both, as when the window itself is hidden, and the sound plays on (ADR-0087).
extension SingletonPlayerWebView {
    /// What decides whether the page has to be drawn.
    struct PageDrawingState {
        var displayMode: DisplayMode = .hidden
        var isPlaying = true
        /// WebKit slows down a page that is neither seen nor heard.
        var isMuted = false
        var isShowingAd = false
        var isAirPlayConnected = false
        /// Synced lyrics need the page's timers to be exact; WebKit rounds them to a second in a page it doesn't draw.
        var isLyricsPollActive = false
        var isNavigating = false

        var needsDrawing: Bool {
            self.displayMode != .hidden || !self.isPlaying || self.isMuted || self.isShowingAd
                || self.isAirPlayConnected || self.isLyricsPollActive || self.isNavigating
        }
    }

    /// How long a track has to play before its page is no longer drawn: the page sets up its player
    /// and its sound quality in the first seconds, partly in animation frames.
    static let undrawnPageDelay: Duration = .seconds(5)
    /// How long the page is drawn for WebKit's AirPlay menu, which belongs to the page's view.
    static let airPlayPickerDrawingTime: Duration = .seconds(60)

    /// Called with every state update of the page, about once a second while a track plays.
    func refreshPageDrawing(now: ContinuousClock.Instant = .now) {
        guard let playerService = self.coordinator?.playerService else { return }
        let state = PageDrawingState(
            displayMode: self.displayMode,
            isPlaying: playerService.isPlaying,
            isMuted: playerService.isMuted,
            isShowingAd: playerService.isShowingAd,
            isAirPlayConnected: playerService.isAirPlayConnected,
            isLyricsPollActive: self.isLyricsPollActive,
            isNavigating: self.isDocumentNavigationInProgress || self.isRouterNavigationPending
        )
        guard !state.needsDrawing else {
            self.drawPage()
            return
        }
        guard let undrawnPageDate = self.undrawnPageDate else {
            self.undrawnPageDate = now + Self.undrawnPageDelay
            return
        }
        if now >= undrawnPageDate, let webView, !webView.isHidden {
            webView.isHidden = true
        }
    }

    /// Draws the page again, for at least `duration`.
    func drawPage(for duration: Duration? = nil) {
        self.undrawnPageDate = duration.map { .now + $0 }
        if let webView, webView.isHidden {
            webView.isHidden = false
        }
    }
}
