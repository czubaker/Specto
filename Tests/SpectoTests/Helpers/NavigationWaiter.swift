import Foundation
import WebKit

// MARK: - NavigationWaiter

/// Awaits the completion of a single `loadHTMLString` navigation.
///
/// Cancellation-aware so the suite's `timeLimit` trait can end a stuck
/// navigation instead of suspending the test run indefinitely, and treats
/// WebContent process termination as a failure rather than waiting forever.
@MainActor
final class NavigationWaiter: NSObject, WKNavigationDelegate {
    private struct ContentProcessTerminatedError: Error {}

    private var continuation: CheckedContinuation<Void, any Error>?

    func waitForLoad(of webView: WKWebView, html: String, baseURL: URL?) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                webView.navigationDelegate = self
                webView.loadHTMLString(html, baseURL: baseURL)
            }
        } onCancel: {
            Task { @MainActor in
                self.finish(throwing: CancellationError())
            }
        }
    }

    private func finish(throwing error: (any Error)? = nil) {
        guard let continuation = self.continuation else { return }
        self.continuation = nil
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        self.finish()
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError error: any Error) {
        self.finish(throwing: error)
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: any Error) {
        self.finish(throwing: error)
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        self.finish(throwing: ContentProcessTerminatedError())
    }
}
