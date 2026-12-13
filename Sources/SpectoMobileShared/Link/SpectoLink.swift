import Foundation

/// The messages the iPhone and Apple Watch apps exchange over WatchConnectivity.
enum SpectoLink {
    /// Bumped when a message changes shape, so an older app on the other side ignores it.
    static let protocolVersion = 1

    /// Keys of the dictionaries WatchConnectivity carries; their values are property-list types.
    enum Key {
        static let version = "version"
        /// A JSON-encoded `LinkedSession`, or empty data once the iPhone has signed out.
        static let session = "session"
        /// A request from the Watch; one of `Request`.
        static let request = "request"
        static let videoID = "videoID"
        /// What came of `Request.play`; one of `PlayOutcome`. An iPhone app from before it
        /// answered with an empty dictionary, which a Watch app from before still takes as "sent":
        /// a new key needs no new protocol version.
        static let outcome = "outcome"
        /// In the iPhone's answer to `Request.play`: it got the request, and what came of it
        /// follows as a message of its own.
        static let outcomeFollows = "outcomeFollows"
    }

    enum Request: String {
        /// "Send me the session again."
        case session
        /// "Play `Key.videoID` on the iPhone."
        case play
    }

    /// What came of the Watch's `Request.play`, as the iPhone knows it when it answers.
    enum PlayOutcome: String, Sendable {
        /// The video is playing on the iPhone.
        case playing
        /// The iPhone couldn't start it now, Specto being off screen (iOS doesn't let an app that
        /// isn't on screen start every sound), and keeps it for when Specto is opened.
        case waiting
        /// Specto is on screen and the video didn't start; its page there says why.
        case failed
    }

    /// The iPhone's answer to `Request.play` when it can tell at once what came of it.
    static func playReply(_ outcome: PlayOutcome) -> [String: Any] {
        [Key.version: self.protocolVersion, Key.outcome: outcome.rawValue]
    }

    /// The iPhone's answer to `Request.play`, sent the moment the request arrives: what came of
    /// it takes the iPhone up to ten seconds to know, and WatchConnectivity didn't wait that long
    /// for an answer (2026-12-13). It follows in `playOutcomeMessage`.
    static func playAcknowledgement() -> [String: Any] {
        [Key.version: self.protocolVersion, Key.outcomeFollows: true]
    }

    /// What the iPhone sends once it knows what came of the Watch's request to play `videoID`.
    static func playOutcomeMessage(_ outcome: PlayOutcome, videoID: String) -> [String: Any] {
        [Key.version: self.protocolVersion, Key.videoID: videoID, Key.outcome: outcome.rawValue]
    }

    /// What the iPhone's answer to `Request.play` says came of it: nil from an iPhone app that
    /// doesn't say, or from a different protocol version.
    static func playOutcome(from reply: [String: Any]) -> PlayOutcome? {
        guard reply[Key.version] as? Int == self.protocolVersion else { return nil }
        return (reply[Key.outcome] as? String).flatMap(PlayOutcome.init(rawValue:))
    }

    /// Whether the iPhone's answer to `Request.play` says that what came of it follows.
    static func outcomeFollows(in reply: [String: Any]) -> Bool {
        reply[Key.version] as? Int == self.protocolVersion && reply[Key.outcomeFollows] as? Bool == true
    }

    /// The video and what came of it, from a `playOutcomeMessage`; nil for any other message.
    static func playOutcomeMessage(from message: [String: Any]) -> (videoID: String, outcome: PlayOutcome)? {
        guard let outcome = self.playOutcome(from: message), let videoID = message[Key.videoID] as? String else { return nil }
        return (videoID, outcome)
    }

    static func encode(_ session: LinkedSession?) -> [String: Any] {
        let data = session.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        return [Key.version: Self.protocolVersion, Key.session: data]
    }

    /// The session in a received dictionary: `.some(nil)` when the iPhone signed out, and nil when
    /// the dictionary carries no session at all or comes from a different protocol version.
    static func decodeSession(from message: [String: Any]) -> LinkedSession?? {
        guard message[Key.version] as? Int == self.protocolVersion,
              let data = message[Key.session] as? Data
        else {
            return nil
        }
        guard !data.isEmpty, let session = try? JSONDecoder().decode(LinkedSession.self, from: data), !session.isEmpty else {
            return .some(nil)
        }
        return .some(session)
    }
}
