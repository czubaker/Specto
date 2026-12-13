#if os(macOS)
    import AppKit
#else
    import UIKit
#endif
import Foundation
import os
import WebKit

// MARK: - WebExtensionHostedWebViewRole

/// Browser-tab identity for Specto-owned playback WebViews exposed to WebKit Web Extensions.
///
/// Specto does not have browser tabs in its UI, but WebKit's extension runtime still
/// needs a tab/window model so content scripts and extension APIs can resolve the
/// `WKWebView` they operate on.
enum WebExtensionHostedWebViewRole: String {
    case musicPlayer
    case youtubeWatch

    var displayTitle: String {
        switch self {
        case .musicPlayer:
            "YouTube Music Playback"
        case .youtubeWatch:
            "YouTube Video Playback"
        }
    }
}

#if compiler(>=5.9)
    @available(macOS 15.4, *)
    @MainActor
    final class SpectoWebExtensionHost {
        private let controller: WKWebExtensionController
        private let logger: Logger
        private let window = SpectoWebExtensionWindow()
        private var tabsByRole: [WebExtensionHostedWebViewRole: SpectoWebExtensionTab] = [:]
        private var tabsByWebViewID: [ObjectIdentifier: SpectoWebExtensionTab] = [:]
        private weak var activeTab: SpectoWebExtensionTab?
        private var didOpenWindow = false
        /// Set once the window was shown without a player (`presentWindow()`); it then stays
        /// open when the last player goes.
        private var keepsWindowOpen = false

        init(controller: WKWebExtensionController, logger: Logger = DiagnosticsLogger.extensions) {
            self.controller = controller
            self.logger = logger
        }

        var registeredTabCount: Int {
            self.tabsByRole.count
        }

        var openWindows: [any WKWebExtensionWindow] {
            guard self.hasWindow else { return [] }
            return [self.window]
        }

        var focusedWindow: (any WKWebExtensionWindow)? {
            self.hasWindow ? self.window : nil
        }

        /// The window is there while a player is, as it always was, and from `presentWindow()`
        /// on, which only iPhone and iPad call: there it is shown before any player exists and
        /// kept when the last one goes. On the Mac, which never presents it, this is exactly
        /// "while a player is".
        private var hasWindow: Bool {
            !self.tabsByRole.isEmpty || (self.keepsWindowOpen && self.didOpenWindow)
        }

        /// Shows extensions Specto's window before any player exists, and says it has focus.
        ///
        /// An extension may wait for a window before it finishes setting up. uBlock Origin
        /// Lite's Safari build reloads all its blocking rules the first time a window gains
        /// focus (its workaround for webkit.org/b/300236). WebKit takes the file it built
        /// for them before when they have not changed (`WebExtensionAddress`); when they
        /// have, after an update, it builds the file again, a minute and more in a simulator.
        /// Shown when extensions load, the window gets that over with before the first video
        /// instead of during it.
        func presentWindow() {
            self.keepsWindowOpen = true
            guard self.didOpenWindow else {
                self.openWindowIfNeeded()
                return
            }
            self.controller.didFocusWindow(self.window)
        }

        @discardableResult
        func register(webView: WKWebView, role: WebExtensionHostedWebViewRole) -> SpectoWebExtensionTab? {
            guard webView.configuration.webExtensionController === self.controller else {
                self.logger.warning("Skipping WebExtension tab registration for \(role.rawValue): configuration uses a different controller")
                return nil
            }

            let webViewID = ObjectIdentifier(webView)
            if let existing = self.tabsByRole[role] {
                if existing.webView !== webView {
                    if let oldWebView = existing.webView {
                        self.tabsByWebViewID.removeValue(forKey: ObjectIdentifier(oldWebView))
                    }
                    existing.webView = webView
                    existing.pendingNavigationURL = nil
                    self.tabsByWebViewID[webViewID] = existing
                    self.controller.didChangeTabProperties([.loading, .title, .URL, .size], for: existing)
                }
                self.activate(existing)
                return existing
            }

            let tab = SpectoWebExtensionTab(role: role, webView: webView)
            tab.window = self.window
            self.tabsByRole[role] = tab
            self.tabsByWebViewID[webViewID] = tab
            self.window.append(tab)

            self.openWindowIfNeeded()
            self.controller.didOpenTab(tab)
            self.activate(tab)

            self.logger.info("Registered WebExtension tab for \(role.rawValue)")
            return tab
        }

        func noteNavigationStarted(for webView: WKWebView, pendingURL: URL?) {
            guard let tab = self.tab(for: webView) else { return }
            tab.pendingNavigationURL = pendingURL ?? tab.pendingNavigationURL
            if tab.pendingNavigationURL?.scheme?.hasPrefix("http") == true {
                self.activate(tab)
            }
            self.controller.didChangeTabProperties([.loading, .URL], for: tab)
        }

        func noteBecameActive(webView: WKWebView) {
            guard let tab = self.tab(for: webView) else { return }
            self.activate(tab)
        }

        func unregister(role: WebExtensionHostedWebViewRole) {
            guard let tab = self.tabsByRole.removeValue(forKey: role) else { return }

            let wasActive = self.activeTab === tab
            if wasActive {
                self.activeTab = nil
                self.window.activeTab = nil
                self.controller.didDeselectTabs([tab])
            }
            let windowWillClose = self.tabsByRole.isEmpty && !self.keepsWindowOpen
            self.tabsByWebViewID = self.tabsByWebViewID.filter { $0.value !== tab }
            self.window.remove(tab)
            self.controller.didCloseTab(tab, windowIsClosing: windowWillClose)
            tab.pendingNavigationURL = nil
            tab.webView = nil
            tab.window = nil

            if windowWillClose {
                self.controller.didCloseWindow(self.window)
                self.controller.didFocusWindow(nil)
                self.didOpenWindow = false
            } else if wasActive, let fallbackTab = self.window.firstTab(excluding: tab) {
                self.activate(fallbackTab)
            }

            self.logger.info("Unregistered WebExtension tab for \(role.rawValue)")
        }

        func noteNavigationFinished(for webView: WKWebView) {
            guard let tab = self.tab(for: webView) else { return }
            tab.pendingNavigationURL = nil
            self.controller.didChangeTabProperties([.loading, .title, .URL], for: tab)
        }

        func noteNavigationFailed(for webView: WKWebView) {
            guard let tab = self.tab(for: webView) else { return }
            tab.pendingNavigationURL = nil
            self.controller.didChangeTabProperties([.loading, .URL], for: tab)
        }

        private func tab(for webView: WKWebView) -> SpectoWebExtensionTab? {
            self.tabsByWebViewID[ObjectIdentifier(webView)]
        }

        private func openWindowIfNeeded() {
            guard !self.didOpenWindow else { return }
            self.didOpenWindow = true
            self.controller.didOpenWindow(self.window)
            self.controller.didFocusWindow(self.window)
        }

        private func activate(_ tab: SpectoWebExtensionTab) {
            guard self.activeTab !== tab else {
                // On iPhone and iPad: already the active tab, in a window that has focus since it
                // opened, so there is nothing new to tell. Telling it again is an event of its own
                // for extensions, one that wakes their background page, and the video's view says
                // it became active every time it moves between its page and the mini player. The
                // Mac tells it again, as it always has.
                #if os(macOS)
                    self.controller.didFocusWindow(self.window)
                #endif
                return
            }

            let previousTab = self.activeTab
            self.activeTab = tab
            self.window.activeTab = tab
            if let previousTab {
                self.controller.didDeselectTabs([previousTab])
            }
            self.controller.didActivateTab(tab, previousActiveTab: previousTab)
            self.controller.didSelectTabs([tab])
            self.controller.didFocusWindow(self.window)
        }
    }

    // MARK: - SpectoWebExtensionTab

    @available(macOS 15.4, *)
    @MainActor
    final class SpectoWebExtensionTab: NSObject, WKWebExtensionTab {
        let role: WebExtensionHostedWebViewRole
        weak var webView: WKWebView?
        weak var window: SpectoWebExtensionWindow?
        var pendingNavigationURL: URL?

        init(role: WebExtensionHostedWebViewRole, webView: WKWebView) {
            self.role = role
            self.webView = webView
            super.init()
        }

        func window(for _: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
            self.window
        }

        func indexInWindow(for _: WKWebExtensionContext) -> Int {
            guard let window = self.window else { return NSNotFound }
            return window.index(of: self) ?? NSNotFound
        }

        func webView(for _: WKWebExtensionContext) -> WKWebView? {
            self.webView
        }

        func title(for _: WKWebExtensionContext) -> String? {
            self.webView?.title ?? self.role.displayTitle
        }

        func url(for _: WKWebExtensionContext) -> URL? {
            self.webView?.url
        }

        func pendingURL(for _: WKWebExtensionContext) -> URL? {
            self.pendingNavigationURL
        }

        func isSelected(for _: WKWebExtensionContext) -> Bool {
            self.window?.activeTab === self
        }

        func isLoadingComplete(for _: WKWebExtensionContext) -> Bool {
            self.pendingNavigationURL == nil && self.webView?.isLoading == false
        }

        func size(for _: WKWebExtensionContext) -> CGSize {
            self.webView?.bounds.size ?? .zero
        }
    }

    // MARK: - SpectoWebExtensionWindow

    @available(macOS 15.4, *)
    @MainActor
    final class SpectoWebExtensionWindow: NSObject, WKWebExtensionWindow {
        private var tabs: [SpectoWebExtensionTab] = []
        weak var activeTab: SpectoWebExtensionTab?

        func append(_ tab: SpectoWebExtensionTab) {
            guard !self.tabs.contains(where: { $0 === tab }) else { return }
            self.tabs.append(tab)
            if self.activeTab == nil {
                self.activeTab = tab
            }
        }

        func remove(_ tab: SpectoWebExtensionTab) {
            self.tabs.removeAll { $0 === tab }
            if self.activeTab === tab {
                self.activeTab = nil
            }
        }

        func index(of tab: SpectoWebExtensionTab) -> Int? {
            self.tabs.firstIndex { $0 === tab }
        }

        func firstTab(excluding excludedTab: SpectoWebExtensionTab) -> SpectoWebExtensionTab? {
            self.tabs.first { $0 !== excludedTab }
        }

        func tabs(for _: WKWebExtensionContext) -> [any WKWebExtensionTab] {
            self.tabs
        }

        func activeTab(for _: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
            self.activeTab
        }

        func windowType(for _: WKWebExtensionContext) -> WKWebExtension.WindowType {
            .normal
        }

        func isPrivate(for _: WKWebExtensionContext) -> Bool {
            false
        }

        #if os(macOS)
            func windowState(for _: WKWebExtensionContext) -> WKWebExtension.WindowState {
                guard let nsWindow = self.representativeNSWindow else { return .normal }
                if nsWindow.styleMask.contains(.fullScreen) {
                    return .fullscreen
                }
                if nsWindow.isMiniaturized {
                    return .minimized
                }
                if nsWindow.isZoomed {
                    return .maximized
                }
                return .normal
            }

            func screenFrame(for _: WKWebExtensionContext) -> CGRect {
                self.representativeNSWindow?.screen?.frame ?? NSScreen.main?.frame ?? .null
            }

            func frame(for _: WKWebExtensionContext) -> CGRect {
                self.representativeNSWindow?.frame ?? .null
            }

            func focus(for _: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
                self.representativeNSWindow?.makeKeyAndOrderFront(nil)
                completionHandler(nil)
            }

            private var representativeNSWindow: NSWindow? {
                for tab in self.tabs {
                    if let window = tab.webView?.window {
                        return window
                    }
                }
                return nil
            }
        #else
            /// An iPhone or iPad window is always a whole scene: nothing to minimize or zoom.
            func windowState(for _: WKWebExtensionContext) -> WKWebExtension.WindowState {
                .normal
            }

            func screenFrame(for _: WKWebExtensionContext) -> CGRect {
                self.representativeWindow?.windowScene?.screen.bounds ?? .null
            }

            func frame(for _: WKWebExtensionContext) -> CGRect {
                self.representativeWindow?.frame ?? .null
            }

            func focus(for _: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
                self.representativeWindow?.makeKey()
                completionHandler(nil)
            }

            private var representativeWindow: UIWindow? {
                for tab in self.tabs {
                    if let window = tab.webView?.window {
                        return window
                    }
                }
                return nil
            }
        #endif
    }
#endif
