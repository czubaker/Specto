import Foundation
import Testing
import WebKit
@testable import Specto

@Suite(.serialized, .tags(.service))
@MainActor
struct SingletonPlayerPageDrawingTests {
    private typealias State = SingletonPlayerWebView.PageDrawingState

    @Test("An unseen page that plays a track isn't drawn")
    func playingTrackNeedsNoDrawing() {
        #expect(!State().needsDrawing)
    }

    @Test("Everything that needs the page's picture, timers or frames keeps it drawn", arguments: [
        State(displayMode: .video),
        State(isPlaying: false),
        State(isMuted: true),
        State(isShowingAd: true),
        State(isAirPlayConnected: true),
        State(isLyricsPollActive: true),
        State(isNavigating: true),
    ])
    func needsDrawing(state: SingletonPlayerWebView.PageDrawingState) {
        #expect(state.needsDrawing)
    }

    @Test("The page is hidden once a track has played for a while, and drawn again on pause")
    func hidesAfterDelayAndDrawsOnPause() {
        let (playerService, webView) = self.makePlayer()
        let singleton = SingletonPlayerWebView.shared
        defer { singleton.tearDown() }
        let start = ContinuousClock.now

        playerService.state = .playing
        singleton.refreshPageDrawing(now: start)
        #expect(!webView.isHidden)
        singleton.refreshPageDrawing(now: start + SingletonPlayerWebView.undrawnPageDelay)
        #expect(webView.isHidden)

        playerService.state = .paused
        singleton.refreshPageDrawing(now: start + SingletonPlayerWebView.undrawnPageDelay)
        #expect(!webView.isHidden)
    }

    @Test("Showing the video or the synced lyrics draws the page at once")
    func videoAndLyricsDrawAtOnce() {
        let (playerService, webView) = self.makePlayer()
        let singleton = SingletonPlayerWebView.shared
        defer { singleton.tearDown() }

        playerService.state = .playing
        self.hidePage(of: singleton)
        #expect(webView.isHidden)
        singleton.updateDisplayMode(.video)
        #expect(!webView.isHidden)
        singleton.updateDisplayMode(.hidden)

        self.hidePage(of: singleton)
        #expect(webView.isHidden)
        singleton.startLyricsPoll(lineRanges: [])
        #expect(!webView.isHidden)
        self.hidePage(of: singleton)
        #expect(!webView.isHidden)
        singleton.stopLyricsPoll()
    }

    @Test("The AirPlay menu keeps the page drawn while it can be open")
    func airPlayMenuKeepsPageDrawn() {
        let (playerService, webView) = self.makePlayer()
        let singleton = SingletonPlayerWebView.shared
        defer { singleton.tearDown() }

        playerService.state = .playing
        self.hidePage(of: singleton)
        singleton.showAirPlayPicker()
        #expect(!webView.isHidden)
        singleton.refreshPageDrawing(now: .now + SingletonPlayerWebView.undrawnPageDelay)
        #expect(!webView.isHidden)
        singleton.refreshPageDrawing(now: .now + SingletonPlayerWebView.airPlayPickerDrawingTime)
        #expect(webView.isHidden)
    }

    private func makePlayer() -> (PlayerService, WKWebView) {
        let singleton = SingletonPlayerWebView.shared
        singleton.tearDown()
        let playerService = PlayerService()
        let webView = singleton.getWebView(
            webKitManager: WebKitManager.makeTestInstance(),
            playerService: playerService
        )
        webView.navigationDelegate = nil
        return (playerService, webView)
    }

    private func hidePage(of singleton: SingletonPlayerWebView) {
        singleton.refreshPageDrawing()
        singleton.refreshPageDrawing(now: .now + SingletonPlayerWebView.undrawnPageDelay)
    }
}
