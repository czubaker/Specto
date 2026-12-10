import Foundation
import Testing
import WebKit
@testable import Specto

// MARK: - YouTubeWatchPageTrimTests

/// The watch page's unused sections stay out of the hidden page: the
/// document-start blackout takes them out of layout, and the live chat iframe
/// is never loaded. The layout tests render a skeleton of YouTube's watch-page
/// DOM in a real WebView, so they check the CSS WebKit applies, not the text.
@Suite(.serialized, .tags(.service))
@MainActor
struct YouTubeWatchPageTrimTests {
    /// The player's ancestor chain in YouTube's default and theater layouts.
    private static let playerChain = [
        "ytd-app", "ytd-page-manager", "ytd-watch-flexy", "#columns", "#primary", "#primary-inner",
        "#player", "#player-container-outer", "#player-container-inner", "#player-container",
        "#ytd-player", "#container", "#movie_player", "#movie_player video",
        "#full-bleed-container", "#player-full-bleed-container",
    ]

    private static let trimmed = [
        "ytd-masthead", "#masthead-container", "#guide", "#secondary", "#related", "#below",
        "ytd-watch-metadata", "ytd-comments", "#chat-container", "ytd-live-chat-frame", "#panels",
        "ytd-engagement-panel-section-list-renderer",
    ]

    private static let watchPageSkeleton = """
    <html><head></head><body>
    <ytd-app>
      <div id="masthead-container"><ytd-masthead>Search</ytd-masthead></div>
      <tp-yt-app-drawer id="guide">Guide</tp-yt-app-drawer>
      <ytd-page-manager>
        <ytd-watch-flexy>
          <div id="full-bleed-container"><div id="player-full-bleed-container"></div></div>
          <div id="columns">
            <div id="primary"><div id="primary-inner">
              <div id="player"><div id="player-container-outer"><div id="player-container-inner">
                <div id="player-container"><ytd-player id="ytd-player"><div id="container">
                  <div id="movie_player"><div class="html5-video-container"><video></video></div></div>
                </div></ytd-player></div>
              </div></div></div>
              <div id="below">
                <ytd-watch-metadata>Title</ytd-watch-metadata>
                <ytd-comments id="comments">Comments</ytd-comments>
              </div>
            </div></div>
            <div id="secondary">
              <div id="chat-container"><ytd-live-chat-frame id="chat">Chat</ytd-live-chat-frame></div>
              <div id="related">Related</div>
            </div>
          </div>
          <div id="panels">
            <ytd-engagement-panel-section-list-renderer>Transcript</ytd-engagement-panel-section-list-renderer>
          </div>
        </ytd-watch-flexy>
      </ytd-page-manager>
    </ytd-app>
    </body></html>
    """

    @Test("The blackout takes unused sections out of layout and keeps the player chain", .timeLimit(.minutes(1)))
    func blackoutTrimsUnusedSections() async throws {
        let webView = try await Self.loadSkeleton(Self.watchPageSkeleton)

        for selector in Self.playerChain {
            let display = try await Self.display(of: selector, in: webView)
            #expect(display != nil && display != "none", "\(selector) is out of layout")
        }
        for selector in Self.trimmed {
            #expect(try await Self.display(of: selector, in: webView) == "none", "\(selector) is laid out")
        }
    }

    @Test("Revealing an interstitial lays the whole page out again", .timeLimit(.minutes(1)))
    func revealRestoresTrimmedSections() async throws {
        let webView = try await Self.loadSkeleton(Self.watchPageSkeleton)
        _ = try await webView.evaluateJavaScript(YouTubeWatchWebView.revealInterstitialScript)

        for selector in Self.trimmed {
            #expect(try await Self.display(of: selector, in: webView) != "none", "\(selector) stays hidden")
        }
    }

    @Test("A trimmed section that holds the marked video chain stays in layout", .timeLimit(.minutes(1)))
    func trimSparesTheMarkedVideoChain() async throws {
        let html = """
        <html><head></head><body>
        <div id="below" class="specto-visible"><div id="movie_player" class="specto-visible">
          <video class="specto-visible"></video>
        </div></div>
        <div id="secondary">Related</div>
        </body></html>
        """
        let webView = try await Self.loadSkeleton(html)

        #expect(try await Self.display(of: "#below", in: webView) != "none")
        #expect(try await Self.display(of: "#secondary", in: webView) == "none")
    }

    @Test(
        "The watch page's live chat iframe is cancelled",
        arguments: [
            "https://www.youtube.com/live_chat?is_popout=0&v=jfKfPfyJRdk",
            "https://www.youtube.com/live_chat_replay?continuation=abc",
            "https://youtube.com/live_chat?v=jfKfPfyJRdk",
        ]
    )
    func liveChatSubframeIsCancelled(url: String) {
        #expect(YouTubeWatchWebView.subframeNavigationPolicy(for: URL(string: url)) == .cancel)
    }

    @Test(
        "Other subframes still load",
        arguments: [
            "about:blank",
            "https://accounts.google.com/ServiceLogin?service=youtube",
            "https://www.youtube.com/embed/aqz-KE-bpKQ",
            "https://www.youtube.com/watch?v=aqz-KE-bpKQ&live_chat=1",
            "https://example.com/live_chat",
        ]
    )
    func otherSubframesAreAllowed(url: String) {
        #expect(YouTubeWatchWebView.subframeNavigationPolicy(for: URL(string: url)) == .allow)
    }

    @Test("A subframe without a URL is allowed")
    func subframeWithoutURLIsAllowed() {
        #expect(YouTubeWatchWebView.subframeNavigationPolicy(for: nil) == .allow)
    }

    // MARK: - Helpers

    private static func loadSkeleton(_ html: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: YouTubeWatchWebView.blackoutScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        try await NavigationWaiter().waitForLoad(
            of: webView,
            html: html,
            baseURL: URL(string: "https://www.youtube.com/")
        )
        return webView
    }

    /// The computed `display` of the first match, or nil when nothing matches.
    private static func display(of selector: String, in webView: WKWebView) async throws -> String? {
        try await webView.callAsyncJavaScript(
            "const el = document.querySelector(selector); return el ? getComputedStyle(el).display : null;",
            arguments: ["selector": selector],
            contentWorld: .page
        ) as? String
    }
}
