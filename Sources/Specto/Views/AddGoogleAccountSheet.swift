import SwiftUI
import WebKit

// MARK: - AddGoogleAccountSession

/// A sign-in kept apart from the signed-in account (ADR-0070): its own
/// cookie jar, in memory only, so Google's page starts signed out and the
/// signed-in account's session isn't touched. Closing the sheet throws the
/// jar away.
@MainActor
@Observable
final class AddGoogleAccountSession {
    let dataStore: WKWebsiteDataStore
    /// A session appeared and is settling.
    private(set) var isFinishing = false
    /// Google's sign-in ended on YouTube Music, as the sign-in sheet's does.
    private(set) var didReachYouTubeMusic = false

    init(dataStore: WKWebsiteDataStore = .nonPersistent()) {
        self.dataStore = dataStore
    }

    /// The sign-in page finished loading `url`.
    func pageDidFinishLoading(_ url: URL?) {
        if url?.scheme?.lowercased() == "https", url?.host?.lowercased() == "music.youtube.com" {
            self.didReachYouTubeMusic = true
        }
    }

    /// Waits until sign-in has reached YouTube Music and the jar holds a
    /// YouTube session that stays the same between two reads, and returns
    /// its auth cookies as an archive, the same archive the backup file
    /// keeps. Nil when cancelled.
    func waitForSignIn(pollInterval: Duration = .milliseconds(500)) async -> Data? {
        var previousDigest: String?
        while !Task.isCancelled {
            try? await Task.sleep(for: pollInterval)
            guard !Task.isCancelled else { return nil }
            guard self.didReachYouTubeMusic else { continue }
            let cookies = await self.dataStore.httpCookieStore.allCookies()
            // The read finishes even when the sheet closed meanwhile.
            guard !Task.isCancelled else { return nil }
            let authCookies = cookies.filter(AuthCookieStorage.isAuthCookie)
            guard case let .archive(data, _) = AuthCookieStorage.makeArchiveResult(from: authCookies) else {
                previousDigest = nil
                continue
            }
            self.isFinishing = true
            // Compare the cookies, as the sign-in sheet's readiness check does,
            // not the archive: two archives of the same cookies can differ,
            // since a dictionary's order isn't fixed.
            let digest = Self.sessionDigest(authCookies)
            if digest == previousDigest {
                return data
            }
            previousDigest = digest
        }
        return nil
    }

    /// The valid auth cookies' domains, paths, names and values, in a fixed
    /// order.
    private static func sessionDigest(_ cookies: [HTTPCookie]) -> String {
        cookies
            .filter { AuthCookieStorage.isValidAuthCookie($0) }
            .map { "\($0.domain)|\($0.path)|\($0.name)|\($0.value)" }
            .sorted()
            .joined(separator: "\n")
    }
}

// MARK: - AddGoogleAccountSheet

/// Signs in to another Google account. The account menu's "Add Google
/// Account…" opens it; once the new account has a session, `onSignedIn`
/// gets it and the sheet closes.
struct AddGoogleAccountSheet: View {
    let onSignedIn: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var session = AddGoogleAccountSession()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(String(localized: "Add a Google Account"))
                    .font(.headline)

                Spacer()

                if self.session.isFinishing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.8)
                        .frame(width: 13, height: 13)
                }

                Button {
                    self.dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Close"))
            }
            .padding()

            Divider()

            AddGoogleAccountWebView(session: self.session)
        }
        .frame(width: 500, height: 650)
        .task {
            guard let archive = await self.session.waitForSignIn() else { return }
            self.onSignedIn(archive)
            self.dismiss()
        }
    }
}

// MARK: - AddGoogleAccountWebView

/// Google's sign-in in the session's own jar. Like the sign-in sheet's web
/// view, it carries no extensions and hides passkeys (ADR-0033).
private struct AddGoogleAccountWebView: NSViewRepresentable {
    let session: AddGoogleAccountSession

    func makeCoordinator() -> Coordinator {
        Coordinator(session: self.session)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = self.session.dataStore
        configuration.userContentController.addUserScript(LoginPasskeySuppression.makeUserScript())
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = WebKitManager.userAgent
        #if DEBUG
            webView.isInspectable = true
        #endif
        if let url = LoginWebView.signInURL {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_: WKWebView, context _: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let session: AddGoogleAccountSession

        init(session: AddGoogleAccountSession) {
            self.session = session
        }

        func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
            self.session.pageDidFinishLoading(webView.url)
        }
    }
}
