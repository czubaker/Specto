import Foundation
import os

// MARK: - YouTubeStreamResolver

/// Finds a stream of a video that the system's own player can open.
///
/// YouTube's web clients answer `player` with formats that need the page's own JavaScript to
/// play, which is why the Mac plays in a web view (ADR-0001). Its `IOS` client answers with an HLS
/// manifest that `AVPlayer` plays as it is. The iPhone, iPad and Apple Watch apps ask this way
/// (ADR-0078). Verified 2026-12-02; see docs/api-discovery.md.
///
/// The request is signed out on purpose: the `IOS` client takes no web cookies. A video that needs
/// an account (age-restricted, private, members only) therefore comes back as not playable, and
/// what is played this way reaches the account's watch history only as the iPhone and iPad apps
/// report it (`SignedOutWatchReporter`, ADR-0080). The Apple Watch reports nothing.
struct YouTubeStreamResolver: Sendable {
    /// The identity of YouTube's iPhone app that the request presents.
    enum Profile {
        static let clientName = "IOS"
        static let clientVersion = "20.10.4"
        /// `X-YouTube-Client-Name` for `IOS`.
        static let clientHeaderID = "5"
        static let deviceModel = "iPhone16,2"
        static let osVersion = "18.3.2.22D82"
        static let userAgent = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
    }

    private static let endpoint = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"

    private let session: URLSession
    private let logger = DiagnosticsLogger.api

    init(session: URLSession = YouTubeStreamResolver.makeSession()) {
        self.session = session
    }

    /// A session with no cookie store, so nothing of the web session rides along.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }

    /// - Parameter language: the `hl` value, which is also the language of YouTube's reason when
    ///   the video won't play.
    func resolve(videoId: String, language: String) async throws -> YouTubeDirectStream {
        let player = try await self.json(for: Self.playerRequest(videoId: videoId, language: language))
        var stream = try YouTubeDirectStreamParser.stream(fromPlayer: player, videoId: videoId)

        // The manifest lists the sound-only playlists. Without them the player can still open
        // the manifest itself, so a failure here is not the video's.
        var manifestRequest = URLRequest(url: stream.manifestURL)
        manifestRequest.setValue(Profile.userAgent, forHTTPHeaderField: "User-Agent")
        if let manifest = try? await self.data(for: manifestRequest), let text = String(data: manifest, encoding: .utf8) {
            stream.audioPlaylists = HLSMultivariantPlaylistParser.audioRenditions(in: text)
            stream.videoHeights = HLSMultivariantPlaylistParser.videoHeights(in: text)
        } else {
            self.logger.error("Could not read the HLS manifest; playing it without picking a sound-only playlist")
        }
        return stream
    }

    static func playerRequest(videoId: String, language: String) throws -> URLRequest {
        guard let url = URL(string: endpoint) else {
            throw YTMusicError.invalidInput("Bad player URL")
        }
        let body: [String: Any] = [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": [
                "client": [
                    "clientName": Profile.clientName,
                    "clientVersion": Profile.clientVersion,
                    "deviceMake": "Apple",
                    "deviceModel": Profile.deviceModel,
                    "osName": "iPhone",
                    "osVersion": Profile.osVersion,
                    "hl": language,
                    "gl": "US",
                    "utcOffsetMinutes": InnerTubeSupport.utcOffsetMinutes(for: .current),
                ],
            ],
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Profile.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Profile.clientHeaderID, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(Profile.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        return request
    }

    private func json(for request: URLRequest) async throws -> [String: Any] {
        let data = try await self.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YTMusicError.parseError(message: "The player response is not a JSON object")
        }
        return json
    }

    private func data(for request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await self.session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw YTMusicError.networkError(underlying: error)
        }
        // No account is involved, so 401 and 403 here are YouTube refusing this request, not an
        // expired sign-in.
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode
            throw YTMusicError.apiError(message: "HTTP \(code ?? 0)", code: code)
        }
        return data
    }
}
