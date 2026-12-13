import CryptoKit
import Foundation

// MARK: - SponsorBlockClient

/// Asks SponsorBlock (sponsor.ajay.app) which parts of a video its community marked: sponsor
/// reads, intros, "like and subscribe" reminders.
///
/// It asks by the first four characters of the video ID's SHA-256 and picks the video out of the
/// answer itself, so the server never learns which video is being watched. Nothing about the
/// viewer or their account is sent. Shape verified 2026-12-03 with
/// `swift run api-explorer sponsorblock <videoId>` (docs/api-discovery.md).
struct SponsorBlockClient: Sendable {
    private static let endpoint = "https://sponsor.ajay.app/api/skipSegments/"

    private let session: URLSession

    init(session: URLSession = SponsorBlockClient.makeSession()) {
        self.session = session
    }

    /// A session with no cookies and no cache: nothing ties one question to the next.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }

    /// The marked parts of `videoId` in `categories`, in the order they come in the video. A video
    /// nobody marked has none; that is not an error.
    func segments(
        videoId: String,
        categories: Set<SponsorBlockSegment.Category>
    ) async throws -> [SponsorBlockSegment] {
        guard !categories.isEmpty, let request = Self.request(videoId: videoId, categories: categories) else { return [] }
        let (data, response) = try await self.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // 404: no video with this prefix has marked parts.
        guard status != 404 else { return [] }
        guard (200 ..< 300).contains(status) else {
            throw YTMusicError.apiError(message: "SponsorBlock: HTTP \(status)", code: status)
        }
        return SponsorBlockParser.segments(from: data, videoId: videoId)
    }

    static func request(videoId: String, categories: Set<SponsorBlockSegment.Category>) -> URLRequest? {
        var components = URLComponents(string: Self.endpoint + Self.hashPrefix(for: videoId))
        let names = categories.map(\.rawValue).sorted().map { "\"\($0)\"" }.joined(separator: ",")
        components?.queryItems = [
            URLQueryItem(name: "categories", value: "[\(names)]"),
            URLQueryItem(name: "actionTypes", value: "[\"skip\"]"),
        ]
        return components?.url.map { URLRequest(url: $0) }
    }

    /// The first four characters of the video ID's SHA-256, in hex.
    static func hashPrefix(for videoId: String) -> String {
        let hash = SHA256.hash(data: Data(videoId.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(hash.prefix(4))
    }
}

// MARK: - SponsorBlockParser

enum SponsorBlockParser {
    /// Picks `videoId` out of the answer for its hash prefix, which lists every video sharing it.
    static func segments(from data: Data, videoId: String) -> [SponsorBlockSegment] {
        guard let videos = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let video = videos.first(where: { $0["videoID"] as? String == videoId }),
              let segments = video["segments"] as? [[String: Any]]
        else { return [] }

        return segments.compactMap { segment -> SponsorBlockSegment? in
            guard segment["actionType"] as? String == "skip",
                  let category = (segment["category"] as? String).flatMap(SponsorBlockSegment.Category.init(rawValue:)),
                  let range = segment["segment"] as? [NSNumber],
                  range.count == 2,
                  let id = segment["UUID"] as? String
            else { return nil }
            let (start, end) = (range[0].doubleValue, range[1].doubleValue)
            guard start.isFinite, end.isFinite, start >= 0, end > start else { return nil }
            return SponsorBlockSegment(
                id: id,
                category: category,
                start: start,
                end: end,
                videoDuration: (segment["videoDuration"] as? NSNumber)?.doubleValue ?? 0
            )
        }
        .sorted { $0.start < $1.start }
    }
}
