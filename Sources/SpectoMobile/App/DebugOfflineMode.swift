#if DEBUG
    import Foundation
    import Network
    import WebKit

    // MARK: - DebugOfflineMode

    /// `-SpectoOffline YES`: every request Specto makes fails, as it does without a connection.
    ///
    /// A simulator has the Mac's network and no Airplane Mode, so this is how what has to work
    /// without a connection (a downloaded video, ADR-0086) is looked at there. It covers the
    /// app's own requests, which end as "not connected to the internet", and its web views,
    /// which are sent to a proxy nobody listens on. It does not cover a stream `AVPlayer`
    /// fetches by itself, and it is not the phone without a connection: for that, Airplane Mode
    /// on a phone.
    enum DebugOfflineMode {
        static let isOn = UserDefaults.standard.bool(forKey: "SpectoOffline")

        /// Has to run before the first `URLSession` is made: a session keeps the protocols its
        /// configuration had at that moment.
        static func startIfAsked() {
            guard self.isOn else { return }
            // `URLSession.shared` asks the registered protocols; a session of its own asks the
            // ones in its configuration, which is why every new configuration gets this one.
            URLProtocol.registerClass(OfflineURLProtocol.self)
            self.exchange("defaultSessionConfiguration", with: #selector(getter: URLSessionConfiguration.spectoOfflineDefault))
            self.exchange("ephemeralSessionConfiguration", with: #selector(getter: URLSessionConfiguration.spectoOfflineEphemeral))
            DiagnosticsLogger.player.info("Test run: offline, every request fails")
        }

        /// Sends what a web view loads to a proxy nobody listens on.
        @MainActor
        static func apply(to store: WKWebsiteDataStore) {
            guard self.isOn else { return }
            store.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: 9))]
        }

        private static func exchange(_ systemName: String, with replacement: Selector) {
            guard let system = class_getClassMethod(URLSessionConfiguration.self, NSSelectorFromString(systemName)),
                  let ours = class_getClassMethod(URLSessionConfiguration.self, replacement)
            else {
                DiagnosticsLogger.player.error("Test run: offline could not replace \(systemName)")
                return
            }
            method_exchangeImplementations(system, ours)
        }
    }

    fileprivate extension URLSessionConfiguration {
        // Each is exchanged with the system's method of the other name, so what looks like a call
        // to itself is the system's configuration.

        @objc dynamic class var spectoOfflineDefault: URLSessionConfiguration {
            failing(self.spectoOfflineDefault)
        }

        @objc dynamic class var spectoOfflineEphemeral: URLSessionConfiguration {
            failing(self.spectoOfflineEphemeral)
        }

        private static func failing(_ configuration: URLSessionConfiguration) -> URLSessionConfiguration {
            configuration.protocolClasses = [OfflineURLProtocol.self] + (configuration.protocolClasses ?? [])
            return configuration
        }
    }

    // MARK: - OfflineURLProtocol

    /// Ends every request over the network the way the system does without a connection.
    private final class OfflineURLProtocol: URLProtocol {
        override static func canInit(with request: URLRequest) -> Bool {
            // A file is not the network.
            ["http", "https"].contains(request.url?.scheme?.lowercased() ?? "")
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            self.client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }

        override func stopLoading() {}
    }
#endif
