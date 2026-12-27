import Foundation
import Observation
import os
import UIKit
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

    /// Plays a video the Watch asked for, and says what came of it. Set as the app starts
    /// (`WatchPlayRequest.connect`), also when iOS launched it in the background for the Watch.
    @ObservationIgnored var onPlayRequest: ((String) async -> SpectoLink.PlayOutcome)?

    @ObservationIgnored private let webKit: WebKitManager
    @ObservationIgnored private let auth: AuthService
    @ObservationIgnored private let account: AccountService
    @ObservationIgnored private let session: WCSession?
    @ObservationIgnored private var pendingSync: Task<Void, Never>?
    /// What went to the Watch at `lastSentAt`; nil for "signed out".
    @ObservationIgnored private var lastSent: LinkedSession?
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
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.playWaitingVideo()
            }
        }
    }

    /// Plays the video the Watch asked for while Specto was off screen, now that it is on screen.
    private func playWaitingVideo() {
        guard UIApplication.shared.applicationState == .active, let onPlayRequest, let videoID = WaitingVideo.take() else { return }
        self.logger.info("Playing the video the Watch asked for while Specto was off screen")
        Task {
            _ = await onPlayRequest(videoID)
        }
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
            await self?.sendSession(onlyIfChanged: true)
        }
    }

    /// Hands the Watch the current session, or tells it the iPhone is signed out.
    ///
    /// - Parameter onlyIfChanged: WebKit reports its cookies changed for every site's cookie, and
    ///   most of those are not in the session: one equal to the last one sent stays here.
    func sendSession(onlyIfChanged: Bool = false) async {
        // Before the saved sign-in has been read there is nothing to tell yet. "Signed out"
        // then would take the Watch's session away, and stop what it plays, every time the
        // iPhone app opens. The state changing sends the session (`observeChanges`).
        guard !self.auth.state.isInitializing else { return }
        guard let session = self.session, session.activationState == .activated else { return }
        self.isWatchAppInstalled = session.isPaired && session.isWatchAppInstalled
        guard self.isWatchAppInstalled else { return }
        let linked = await self.currentSession()
        if onlyIfChanged, self.lastSentAt != nil, linked == self.lastSent {
            return
        }
        do {
            try session.updateApplicationContext(SpectoLink.encode(linked))
            self.lastSent = linked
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
            guard let videoID else {
                reply.send(SpectoLink.playReply(.failed))
                return
            }
            // The Watch hears at once that the request arrived, and what came of it later.
            reply.send(SpectoLink.playAcknowledgement())
            // A new request takes the place of one that waited.
            WaitingVideo.clear()
            // A video that can't start now waits for Specto to be opened.
            let outcome = await self.onPlayRequest?(videoID) ?? .waiting
            if outcome == .waiting {
                WaitingVideo.keep(videoID)
                // Specto may have come on screen just now, after the request looked.
                self.playWaitingVideo()
            }
            self.logger.info("Play on iPhone for the Watch: \(outcome.rawValue, privacy: .public)")
            self.send(outcome, for: videoID)
        }
    }

    /// Tells the Watch what came of its request: at once while it can be reached, and otherwise
    /// queued, for the Watch app to get when it runs again.
    private func send(_ outcome: SpectoLink.PlayOutcome, for videoID: String) {
        guard let session = self.session, session.activationState == .activated else { return }
        let message = SpectoLink.playOutcomeMessage(outcome, videoID: videoID)
        if session.isReachable {
            session.sendOrQueue(message)
        } else {
            session.transferUserInfo(message)
        }
    }
}

// MARK: - WCSession

private extension WCSession {
    /// Sends `message` to the Watch app now, or queues it when that fails.
    ///
    /// WatchConnectivity calls `sendMessage`'s handlers on a queue of its own, where a closure
    /// written in a main-actor method stops the app (Swift 6 checks the actor it belongs to):
    /// the handler is written here, outside any actor.
    nonisolated func sendOrQueue(_ message: [String: Any]) {
        self.sendMessage(message, replyHandler: nil) { error in
            DiagnosticsLogger.auth.info("The Watch didn't take the message now (\(error.localizedDescription)); queued it")
            self.transferUserInfo(message)
        }
    }
}

// MARK: - WaitingVideo

/// A video the Watch asked to play while the iPhone couldn't start it, kept until Specto is
/// opened. It is kept in the defaults because iOS may end an app it woke for the Watch long
/// before anyone opens it, and only for a while: a video asked for hours ago would start
/// unbidden.
enum WaitingVideo {
    private static let key = "watchWaitingVideo"
    private static let lifetime: TimeInterval = 30 * 60

    static func keep(_ videoID: String) {
        UserDefaults.standard.set(["videoID": videoID, "keptAt": Date()], forKey: self.key)
    }

    /// Forgets the waiting video: something else plays, or a new request came.
    static func clear() {
        UserDefaults.standard.removeObject(forKey: self.key)
    }

    /// The waiting video, taken out so that it plays once; nil if none waits or it waited too long.
    static func take() -> String? {
        guard let stored = UserDefaults.standard.dictionary(forKey: self.key) else { return nil }
        UserDefaults.standard.removeObject(forKey: self.key)
        guard let videoID = stored["videoID"] as? String, let keptAt = stored["keptAt"] as? Date,
              Date().timeIntervalSince(keptAt) < self.lifetime
        else { return nil }
        return videoID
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
