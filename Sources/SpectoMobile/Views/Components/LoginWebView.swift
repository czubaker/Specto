import SwiftUI
import WebKit

/// The web view of the sign-in sheet (`Sources/Specto/Views/LoginSheet.swift`, shared with the
/// Mac): Google's own sign-in page, in the app's cookie store.
struct LoginWebView: UIViewRepresentable {
    @Environment(WebKitManager.self) private var webKitManager

    /// Called when sign-in has gone all the way through to YouTube Music.
    var onNavigationToYouTubeMusic: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onNavigationToYouTubeMusic: self.onNavigationToYouTubeMusic)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = self.webKitManager.createSessionSwitchWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        // The configuration presents the web view as desktop Safari, as Safari on iPad does
        // (`WebKitManager.applyDesktopClassBrowsing`); a custom user agent would undo that.
        webView.allowsBackForwardNavigationGestures = true
        #if DEBUG
            webView.isInspectable = true
        #endif

        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&passive=true&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26app%3Ddesktop%26hl%3Den%26next%3Dhttps%253A%252F%252Fmusic.youtube.com%252F") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_: WKWebView, context _: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onNavigationToYouTubeMusic: (() -> Void)?

        init(onNavigationToYouTubeMusic: (() -> Void)?) {
            self.onNavigationToYouTubeMusic = onNavigationToYouTubeMusic
        }

        func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
            if let url = webView.url, url.host?.contains("music.youtube.com") == true {
                self.onNavigationToYouTubeMusic?()
            }
        }
    }
}
