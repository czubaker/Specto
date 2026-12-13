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
    }

    enum Request: String {
        /// "Send me the session again."
        case session
        /// "Play `Key.videoID` on the iPhone."
        case play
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
