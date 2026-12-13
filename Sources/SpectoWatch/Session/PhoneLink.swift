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

    /// What came of the latest request to play each video, as the iPhone told it after
    /// acknowledging the request (`SpectoLink.playOutcomeMessage`).
    private(set) var playOutcomes: [String: ReceivedOutcome] = [:]

    struct ReceivedOutcome: Equatable {
        let outcome: SpectoLink.PlayOutcome
        let receivedAt: Date
    }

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
        // `-SpectoAskPhone` asks even when the iPhone seems out of reach, so that the error
        // handler runs too (a Watch app started from the Mac at night saw it out of reach).
        let isReachable = self.session.isReachable || WatchDebugLaunch.asksPhone
        guard self.session.activationState == .activated, isReachable else {
            self.logger.info("The iPhone can't be asked for its session now")
            return
        }
        let message: [String: Any] = [
            SpectoLink.Key.version: SpectoLink.protocolVersion,
            SpectoLink.Key.request: SpectoLink.Request.session.rawValue,
        ]
        self.session.send(message) { reply, _ in
            guard let reply else { return }
            DiagnosticsLogger.auth.info("The iPhone answered the request for its session")
            guard let received = SpectoLink.decodeSession(from: reply) else { return }
            Task { @MainActor in
                self.onSession?(received)
            }
        }
    }

    /// What came of asking the iPhone to play a video.
    enum PlayAnswer: Equatable, Sendable {
        /// The iPhone couldn't be reached: the request didn't go.
        case unreachable
        /// The iPhone got the request and says nothing more: an app from before it did, or its
        /// answer was lost.
        case delivered
        /// The iPhone got the request, and what came of it follows (`playOutcomes`).
        case acknowledged
        case outcome(SpectoLink.PlayOutcome)
    }

    /// Asks the iPhone app to play a video. The iPhone answers the moment the request arrives,
    /// and says what came of it a few seconds later (`playOutcomes`).
    func playOnPhone(videoID: String) async -> PlayAnswer {
        guard self.session.activationState == .activated, self.session.isReachable else { return .unreachable }
        let message: [String: Any] = [
            SpectoLink.Key.version: SpectoLink.protocolVersion,
            SpectoLink.Key.request: SpectoLink.Request.play.rawValue,
            SpectoLink.Key.videoID: videoID,
        ]
        return await withCheckedContinuation { continuation in
            self.session.send(message) { reply, failure in
                guard let reply else {
                    // These two errors come after the iPhone got the request: only its answer
                    // is missing, and what came of the request may still follow.
                    let wasDelivered = failure == .messageReplyTimedOut || failure == .messageReplyFailed
                    continuation.resume(returning: wasDelivered ? .delivered : .unreachable)
                    return
                }
                if SpectoLink.outcomeFollows(in: reply) {
                    continuation.resume(returning: .acknowledged)
                } else {
                    continuation.resume(returning: SpectoLink.playOutcome(from: reply).map(PlayAnswer.outcome) ?? .delivered)
                }
            }
        }
    }

    private func received(_ outcome: SpectoLink.PlayOutcome, for videoID: String) {
        self.logger.info("The iPhone says what came of Play on iPhone: \(outcome.rawValue, privacy: .public)")
        self.playOutcomes[videoID] = ReceivedOutcome(outcome: outcome, receivedAt: Date())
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
            if waiting == nil || WatchDebugLaunch.asksPhone {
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

    nonisolated func session(_: WCSession, didReceiveMessage message: [String: Any]) {
        guard let received = SpectoLink.playOutcomeMessage(from: message) else { return }
        Task { @MainActor in
            self.received(received.outcome, for: received.videoID)
        }
    }

    /// What the iPhone queued while the Watch app couldn't be reached.
    nonisolated func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let received = SpectoLink.playOutcomeMessage(from: userInfo) else { return }
        Task { @MainActor in
            self.received(received.outcome, for: received.videoID)
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let isReachable = session.isReachable
        Task { @MainActor in
            self.isPhoneReachable = isReachable
        }
    }
}

// MARK: - WCSession

private extension WCSession {
    /// Sends `message` to the iPhone app. `replied` gets the iPhone's answer, or nil and the
    /// error when the message could not be sent or the answer didn't come.
    ///
    /// WatchConnectivity calls `sendMessage`'s handlers on a queue of its own. A closure written
    /// in a main-actor method belongs to the main actor, and Swift 6 checks that when it starts:
    /// on that queue the check stops the app ("Incorrect actor executor assumption"). So the
    /// handlers are written here, outside any actor, and `replied` is `@Sendable`, which keeps
    /// the closures passed to it from belonging to one either.
    nonisolated func send(_ message: [String: Any], replied: @escaping @Sendable ([String: Any]?, WCError.Code?) -> Void) {
        self.sendMessage(message) { reply in
            replied(reply, nil)
        } errorHandler: { error in
            DiagnosticsLogger.auth.error("The iPhone did not answer: \(error.localizedDescription)")
            replied(nil, (error as? WCError)?.code)
        }
    }
}
