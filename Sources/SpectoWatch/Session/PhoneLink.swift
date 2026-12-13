import Foundation
import Observation
import os
import WatchConnectivity

// MARK: - PhoneLink

/// The Watch's end of the link to the iPhone app: receives the session, and sends requests.
@MainActor
@Observable
final class PhoneLink: NSObject {
    /// Whether the iPhone app can be asked something right now.
    private(set) var isPhoneReachable = false

    /// Called with each session the iPhone sends; nil is its sign-out.
    @ObservationIgnored var onSession: ((LinkedSession?) -> Void)?

    @ObservationIgnored private let session = WCSession.default
    @ObservationIgnored private let logger = DiagnosticsLogger.auth

    func activate() {
        self.session.delegate = self
        self.session.activate()
    }

    /// Asks the iPhone for the session now, instead of waiting for its next change.
    func requestSession() {
        guard self.session.activationState == .activated, self.session.isReachable else { return }
        let message: [String: Any] = [
            SpectoLink.Key.version: SpectoLink.protocolVersion,
            SpectoLink.Key.request: SpectoLink.Request.session.rawValue,
        ]
        self.session.sendMessage(message) { reply in
            guard let received = SpectoLink.decodeSession(from: reply) else { return }
            Task { @MainActor in
                self.onSession?(received)
            }
        } errorHandler: { error in
            DiagnosticsLogger.auth.error("The iPhone did not answer: \(error.localizedDescription)")
        }
    }

    /// Asks the iPhone app to play a video. Returns whether the iPhone took the request.
    func playOnPhone(videoID: String) async -> Bool {
        guard self.session.activationState == .activated, self.session.isReachable else { return false }
        let message: [String: Any] = [
            SpectoLink.Key.version: SpectoLink.protocolVersion,
            SpectoLink.Key.request: SpectoLink.Request.play.rawValue,
            SpectoLink.Key.videoID: videoID,
        ]
        return await withCheckedContinuation { continuation in
            self.session.sendMessage(message) { _ in
                continuation.resume(returning: true)
            } errorHandler: { _ in
                continuation.resume(returning: false)
            }
        }
    }

    private func received(_ session: LinkedSession??) {
        guard let session else { return }
        self.onSession?(session)
    }
}

// MARK: WCSessionDelegate

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith _: WCSessionActivationState, error _: (any Error)?) {
        // What the iPhone sent while the Watch app wasn't running is waiting here.
        let waiting = SpectoLink.decodeSession(from: session.receivedApplicationContext)
        let isReachable = session.isReachable
        Task { @MainActor in
            self.isPhoneReachable = isReachable
            self.received(waiting)
            if waiting == nil {
                self.requestSession()
            }
        }
    }

    nonisolated func session(_: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let received = SpectoLink.decodeSession(from: applicationContext)
        Task { @MainActor in
            self.received(received)
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let isReachable = session.isReachable
        Task { @MainActor in
            self.isPhoneReachable = isReachable
        }
    }
}
