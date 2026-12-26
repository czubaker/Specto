import WebKit

extension WebKitManager {
    /// Makes a web view present itself as desktop Safari the way Safari on iPad does.
    ///
    /// Specto loads YouTube's desktop pages on every platform. On the Mac a Safari user
    /// agent string is enough. On iPhone and iPad a string alone leaves `navigator.platform`
    /// saying "iPhone" under a Macintosh user agent, and YouTube stops the stream about a
    /// minute in (`ump.spsrejectfailure`: its proof of a genuine browser was refused).
    /// WebKit's desktop mode changes the user agent and the platform together. Web views
    /// configured this way must not also set `customUserAgent`.
    static func applyDesktopClassBrowsing(to configuration: WKWebViewConfiguration) {
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        // A web view's user agent ends after "(KHTML, like Gecko)"; Safari's goes on with its
        // version, which has been the system's since Safari 26. Google refuses to sign in a
        // browser that doesn't name itself.
        let system = ProcessInfo.processInfo.operatingSystemVersion
        configuration.applicationNameForUserAgent = "Version/\(system.majorVersion).\(system.minorVersion) Safari/605.1.15"
        #if DEBUG
            // A test run without a connection (`-SpectoOffline YES`). Every web view's
            // configuration comes through here, with its data store already set.
            DebugOfflineMode.apply(to: configuration.websiteDataStore)
        #endif
    }
}
