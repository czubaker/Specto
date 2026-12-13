import Foundation

// MARK: - YouTubeWatchReport

/// What it takes to tell YouTube that an account watches a video, the way YouTube's own player
/// does: the video is in the account's watch history once its playback address is asked for,
/// and the watch-time address says how much of it was seen.
///
/// A `player` answer given to a signed-in account names both addresses (`playbackTracking`).
/// Measured on an iPhone on 2026-12-11 with the app's `WEB` client: both are on
/// `s.youtube.com`, a `GET` of the playback address with the account's cookies answers `204`,
/// and the video is in the account's history four seconds later.
///
/// The addresses are made for one session and are asked for with the account's cookies, so one
/// that is not where YouTube was seen to put it, or that names another video, makes no report.
struct YouTubeWatchReport: Sendable, Equatable {
    let videoId: String
    /// The address that says playback began.
    let playbackURL: URL
    /// The address that says how much was watched, where the answer names one.
    let watchtimeURL: URL?
    /// The video's length in seconds, as the addresses give it. A live stream's say `len=0`
    /// (2026-12-12): it has none, and what is watched of it is not cut to one.
    let length: Double?
    /// The name of this one playback (`cpn`), the same in everything said about it.
    let playbackNonce: String
    /// The account the answer was given to (`AuthService.accountIdentityGeneration`): what was
    /// begun for one account is not finished for another.
    let accountGeneration: UInt64

    static let host = "s.youtube.com"
    static let playbackPath = "/api/stats/playback"
    static let watchtimePath = "/api/stats/watchtime"

    /// - Parameter json: a `player` answer.
    init?(
        player json: [String: Any],
        videoId: String,
        accountGeneration: UInt64,
        playbackNonce: String = YouTubeWatchReport.makePlaybackNonce()
    ) {
        let tracking = json["playbackTracking"] as? [String: Any]
        guard let playbackURL = Self.address(tracking?["videostatsPlaybackUrl"], path: Self.playbackPath, videoId: videoId) else {
            return nil
        }
        self.videoId = videoId
        self.playbackURL = playbackURL
        self.watchtimeURL = Self.address(tracking?["videostatsWatchtimeUrl"], path: Self.watchtimePath, videoId: videoId)
        self.length = URLComponents(url: playbackURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "len" }?.value.flatMap(Double.init)
            .flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.playbackNonce = playbackNonce
        self.accountGeneration = accountGeneration
    }

    /// The request that says playback began.
    var playbackRequestURL: URL? {
        Self.adding(["ver": "2", "cpn": self.playbackNonce, "cmt": "0"], to: self.playbackURL)
    }

    /// The request that says the video was watched from its start for `seconds`, no further
    /// than it is long.
    func watchtimeRequestURL(seconds: Double) -> URL? {
        guard let watchtimeURL = self.watchtimeURL, seconds.isFinite else { return nil }
        let watched = max(0, min(seconds, self.length ?? seconds))
        let text = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), watched)
        return Self.adding(["ver": "2", "cpn": self.playbackNonce, "st": "0", "et": text, "cmt": text], to: watchtimeURL)
    }

    /// Sixteen characters of the alphabet YouTube's player names a playback with.
    static func makePlaybackNonce() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return String((0 ..< 16).compactMap { _ in alphabet.randomElement() })
    }

    /// Whether the account's cookies may go to this address: YouTube's statistics host over
    /// HTTPS, at the path of the report meant, about this video.
    static func isReportAddress(_ url: URL, path: String, videoId: String) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == self.host,
              url.port == nil, url.user == nil, url.path == path
        else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.first { $0.name == "docid" }?.value == videoId
    }

    private static func address(_ entry: Any?, path: String, videoId: String) -> URL? {
        guard let base = (entry as? [String: Any])?["baseUrl"] as? String, let url = URL(string: base),
              isReportAddress(url, path: path, videoId: videoId)
        else { return nil }
        return url
    }

    /// The address with these parameters in place of any it has by the same names. What the
    /// address came with is left as it is written: its values hold tokens whose escaping is
    /// YouTube's own.
    private static func adding(_ parameters: [String: String], to url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = (components.percentEncodedQueryItems ?? []).filter { parameters[$0.name] == nil }
        items.append(contentsOf: parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
        components.percentEncodedQueryItems = items
        return components.url
    }
}

// MARK: - YouTubeWatchReportRedirectRefusal

/// Keeps a watch report's request where it was sent. The request carries the account's cookies
/// by hand, and a redirect would take them along to an address nothing has checked: it is not
/// followed, and its answer is what the request gets.
final class YouTubeWatchReportRedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
