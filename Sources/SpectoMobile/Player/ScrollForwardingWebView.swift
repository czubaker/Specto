import WebKit

/// The web view the YouTube player is created with.
///
/// On the Mac the class of this name hands scroll-wheel events to the page behind the video. On
/// iPhone and iPad the same job is switching the web view's own scrolling off: the extracted watch
/// document has nothing to scroll, and a drag over the video should scroll the watch page under
/// it. An interstitial (consent, sign-in, CAPTCHA) is an ordinary page and keeps its scrolling.
final class ScrollForwardingWebView: WKWebView {
    private var urlObservation: NSKeyValueObservation?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.scrollView.bounces = false
        self.isOpaque = false
        self.backgroundColor = .black
        self.scrollView.backgroundColor = .black
        self.updateScrolling()
        self.urlObservation = self.observe(\.url) { webView, _ in
            Task { @MainActor in
                webView.updateScrolling()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The page is shown whole for a moment (YouTube's cookie question): let it scroll.
    var showsWholePage = false {
        didSet {
            self.updateScrolling()
        }
    }

    private func updateScrolling() {
        self.scrollView.isScrollEnabled = self.showsWholePage
            || WebPlaybackDocumentGeneration.isTrustedIntermediaryURL(self.url)
    }
}
