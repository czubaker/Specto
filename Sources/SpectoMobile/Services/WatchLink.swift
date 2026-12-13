import Foundation
import Observation
import os
import WatchConnectivity

// MARK: - WatchLink

/// The iPhone's end of the link to the Apple Watch app.
///
/// The Watch can't sign in by itself, so the iPhone hands it the Google session it holds and
/// keeps it current: every change to the cookies, the account or the language is sent again as
/// the "application context", of which the Watch only ever gets the latest. It also answers the
/// Watch's requests, such as playing a video here.
@MainActor
@Observable
final class WatchLink: NSObject {
    /// Whether a Watch with Specto on it is paired with this iPhone.
    private(set) var isWatchAppInstalled = false

    /// When the session last went to the Watch.
    private(set) var lastSentAt: Date?

    /// Called when the Watch asks the iPhone to play a video.
    @ObservationIgnored var onPlayRequest: ((String) -> Void)?

    @ObservationIgnored private let webKit: WebKitManager
    @ObservationIgnored private let auth: AuthService
    @ObservationIgnored private let account: AccountService
    @ObservationIgnored private let session: WCSession?
    @ObservationIgnored private var pendingSync: Task<Void, Never>?
    @ObservationIgnored private let logger = DiagnosticsLogger.auth

    init(webKit: WebKitManager, auth: AuthService, account: AccountService) {
        self.webKit = webKit
        self.auth = auth
        self.account = account
        self.session = WCSession.isSupported() ? WCSession.default : nil
        super.init()
        self.session?.delegate = self
        self.session?.activate()
        self.observeChanges()
    }

    /// Sends the session again a moment after anything it is made of changes. WebKit rotates
    /// cookies in bursts, so the changes are gathered first.
    private func observeChanges() {
        withObservationTracking {
            _ = self.webKit.cookiesDidChange
            _ = self.auth.state
            _ = self.account.currentAccount
            _ = SettingsManager.shared.contentLanguage
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.scheduleSync()
                self?.observeChanges()
            }
        }
    }

    private func scheduleSync() {
        self.pendingSync?.cancel()
        self.pendingSync = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.sendSession()
        }
    }

    /// Hands the Watch the current session, or tells it the iPhone is signed out.
    func sendSession() async {
        // Before the saved sign-in has been read there is nothing to tell yet. "Signed out"
        // then would take the Watch's session away, and stop what it plays, every time the
        // iPhone app opens. The state changing sends the session (`observeChanges`).
        guard !self.auth.state.isInitializing else { return }
        guard let session = self.session, session.activationState == .activated else { return }
        self.isWatchAppInstalled = session.isPaired && session.isWatchAppInstalled
        guard self.isWatchAppInstalled else { return }
        let linked = await self.currentSession()
        do {
            try session.updateApplicationContext(SpectoLink.encode(linked))
            self.lastSentAt = Date()
        } catch {
            self.logger.error("Could not send the session to the Watch: \(error.localizedDescription)")
        }
    }

    private func currentSession() async -> LinkedSession? {
        guard self.auth.hasPersonalAccount else { return nil }
        let cookies = await self.webKit.getAllCookies().filter(LinkedSession.carries)
        guard !cookies.isEmpty else { return nil }
        return LinkedSession(
            cookies: cookies.map(LinkedCookie.init),
            brandAccountID: self.account.currentBrandId,
            accountName: self.account.currentAccount?.name,
            contentLanguage: SettingsManager.shared.contentLanguage.rawValue
        )
    }

    private func handle(request: SpectoLink.Request, videoID: String?, reply: SendableReply) async {
        switch request {
        case .session:
            // An answer without a session in it changes nothing on the Watch.
            guard !self.auth.state.isInitializing else {
                reply.send([:])
                return
            }
            await reply.send(SpectoLink.encode(self.currentSession()))
        case .play:
            if let videoID {
                self.onPlayRequest?(videoID)
            }
            reply.send([:])
        }
    }
}

// MARK: - SendableReply

/// WatchConnectivity's reply closure, which is safe to call from any thread but isn't marked so.
private struct SendableReply: @unchecked Sendable {
    let handler: ([String: Any]) -> Void

    func send(_ message: [String: Any]) {
        self.handler(message)
    }
}

// MARK: - WatchLink + WCSessionDelegate

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_: WCSession, activationDidCompleteWith _: WCSessionActivationState, error _: (any Error)?) {
        Task { @MainActor in
            await self.sendSession()
        }
    }

    nonisolated func sessionDidBecomeInactive(_: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // The user switched to another Watch: connect to that one.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_: WCSession) {
        Task { @MainActor in
            await self.sendSession()
        }
    }

    nonisolated func session(
        _: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        let reply = SendableReply(handler: replyHandler)
        guard message[SpectoLink.Key.version] as? Int == SpectoLink.protocolVersion,
              let request = (message[SpectoLink.Key.request] as? String).flatMap(SpectoLink.Request.init(rawValue:))
        else {
            reply.send([:])
            return
        }
        let videoID = message[SpectoLink.Key.videoID] as? String
        Task { @MainActor in
            await self.handle(request: request, videoID: videoID, reply: reply)
        }
    }
}
