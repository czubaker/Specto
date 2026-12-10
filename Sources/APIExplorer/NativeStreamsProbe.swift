import Foundation

// MARK: - NativeStreamRoute

// `streams <videoId> [route]` and `stream-coverage <id…>`: whether a video can play in `AVPlayer`
// with no web page under it, and through which InnerTube client. Every request is signed out:
// the session holds only `SOCS=CAI` (the EU consent answer) and a visitor ID that YouTube itself
// hands out. Stream URLs, visitor IDs and tokens carry the caller's IP address or identity, so
// none is printed; only statuses, counts and sizes are.
//
// "Plays fully" means a request near the end of the stream succeeds: the segment at 90% of an
// HLS media playlist, or a kilobyte at 90% of a plain file. YouTube serves the first megabytes
// of a file to anyone and refuses deeper ranges without its attestation (PO) token, so a check
// at the start alone says nothing.

/// One way of asking for a video's streams.
struct NativeStreamRoute: Sendable {
    enum Kind: Sendable {
        /// `POST youtubei/v1/player` as the given client.
        case innertube
        /// `GET /watch?v=…` and the `ytInitialPlayerResponse` the server writes into the page,
        /// which is what Specto's watch-page web view starts from.
        case watchPage
        /// `GET /embed/…` and the player response the embed page carries.
        case embedPage
    }

    let name: String
    let kind: Kind
    var clientName = ""
    var clientVersion = ""
    var headerID = ""
    let userAgent: String
    var extraClient: [String: any Sendable] = [:]
    var thirdPartyEmbedURL: String?
    var usesVisitorData = true

    static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    static let chromeUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    static let iPhoneSafariUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_3_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1"
    static let avPlayerUserAgent = "AppleCoreMedia/1.0.0.24E248 (Macintosh; U; Intel Mac OS X 15_4; en_us)"

    /// The routes the coverage table compares. `webVersion` is the web client's current version,
    /// read from the home page, which the web-family clients must present.
    static func all(webVersion: String) -> [NativeStreamRoute] {
        [
            NativeStreamRoute(
                name: "ios", kind: .innertube, clientName: "IOS", clientVersion: "20.10.4", headerID: "5",
                userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
                extraClient: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]
            ),
            NativeStreamRoute(
                name: "android_vr", kind: .innertube, clientName: "ANDROID_VR", clientVersion: "1.65.10", headerID: "28",
                userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
                extraClient: ["deviceMake": "Oculus", "deviceModel": "Quest 3", "androidSdkVersion": 32, "osName": "Android", "osVersion": "12L"]
            ),
            // The web client with Safari's user agent: what a WebKit page asks as.
            NativeStreamRoute(
                name: "web_safari", kind: .innertube, clientName: "WEB", clientVersion: webVersion, headerID: "1",
                userAgent: self.safariUserAgent, extraClient: ["browserName": "Safari", "browserVersion": "17.0", "osName": "Macintosh", "osVersion": "10_15_7", "platform": "DESKTOP"]
            ),
            NativeStreamRoute(
                name: "web_chrome", kind: .innertube, clientName: "WEB", clientVersion: webVersion, headerID: "1",
                userAgent: self.chromeUserAgent, extraClient: ["browserName": "Chrome", "browserVersion": "131.0.0.0", "platform": "DESKTOP"]
            ),
            NativeStreamRoute(
                name: "mweb", kind: .innertube, clientName: "MWEB", clientVersion: webVersion, headerID: "2",
                userAgent: self.iPhoneSafariUserAgent, extraClient: ["browserName": "Safari", "platform": "MOBILE", "osName": "iPhone"]
            ),
            NativeStreamRoute(
                name: "tv", kind: .innertube, clientName: "TVHTML5", clientVersion: "7.20250923.13.00", headerID: "7",
                userAgent: "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/25.lts.30.1034943-gold (unlike Gecko), Unknown_TV_Unknown_0/Unknown (Unknown, Unknown)"
            ),
            NativeStreamRoute(
                name: "web_embedded", kind: .innertube, clientName: "WEB_EMBEDDED_PLAYER", clientVersion: "1.20250923.21.00", headerID: "56",
                userAgent: self.safariUserAgent, thirdPartyEmbedURL: "https://www.google.com/"
            ),
            NativeStreamRoute(
                name: "tv_embedded", kind: .innertube, clientName: "TVHTML5_SIMPLY_EMBEDDED_PLAYER", clientVersion: "2.0", headerID: "85",
                userAgent: "Mozilla/5.0 (PlayStation; PlayStation 4/12.00) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.4 Safari/605.1.15",
                thirdPartyEmbedURL: "https://www.youtube.com/"
            ),
            NativeStreamRoute(name: "watch_page_safari", kind: .watchPage, userAgent: self.safariUserAgent),
            NativeStreamRoute(name: "watch_page_chrome", kind: .watchPage, userAgent: self.chromeUserAgent),
            NativeStreamRoute(name: "embed_page_safari", kind: .embedPage, userAgent: self.safariUserAgent),
        ]
    }
}

// MARK: - NativeStreamResult

/// What one route gave for one video.
struct NativeStreamResult: Sendable {
    var http = 0
    var status = "—"
    var reason: String?
    var hasHLS = false
    var hasSABR = false
    var hasDASH = false
    var adaptive = 0
    var adaptivePlain = 0
    var adaptiveCiphered = 0
    var adaptiveWithN = 0
    var muxedPlain = 0
    var isLive = false
    var lengthSeconds = 0
    var expiresInSeconds = 0
    /// HLS: master status, variant count, the media playlist's segment count, and the status of
    /// the segment at 90% (the last one for live).
    var hlsMaster = 0
    var hlsVariants = 0
    var hlsAudioRenditions = 0
    var hlsSegments = 0
    var hlsStartSegment = 0
    var hlsEndSegment = 0
    var hlsEndSegmentKBps = 0
    var hlsTopHeight = 0
    var hlsSubtitles = 0
    /// Plain files: a kilobyte at 10% and 90% of the best mp4 picture and AAC sound.
    var videoStart = 0
    var videoEnd = 0
    var audioStart = 0
    var audioEnd = 0
    var muxedEnd = 0
    var midMegabyteKBps = 0
    var note: String?

    /// The verdict for the table.
    var verdict: String {
        if self.hasHLS, self.hlsEndSegment == 200 {
            return "HLS full"
        }
        if self.videoEnd == 206, self.audioEnd == 206 {
            return "files full"
        }
        if self.muxedEnd == 206 {
            return "360p full"
        }
        if self.audioEnd == 206 {
            return "audio full"
        }
        if self.hasHLS {
            return "HLS cut (\(self.hlsEndSegment))"
        }
        if self.videoStart == 206 || self.audioStart == 206 {
            return "start only"
        }
        if self.status != "OK" {
            return self.status
        }
        if self.adaptiveCiphered > 0, self.adaptivePlain == 0 {
            return "ciphered"
        }
        if self.hasSABR, self.adaptive == 0 {
            return "SABR only"
        }
        return "no stream"
    }
}

// MARK: - NativeStreamProber

/// Runs the probes. One instance keeps one signed-out session, its visitor ID and the web
/// client's version for every request it makes.
final class NativeStreamProber: @unchecked Sendable {
    let session: URLSession
    private(set) var webVersion = "2.20251208.00.00"
    private(set) var visitorData: String?
    private(set) var webVisitorData: String?
    var verbose = false

    init() {
        let configuration = webClientConfiguration(authenticated: false)
        configuration.timeoutIntervalForRequest = 20
        configuration.urlCache = nil
        self.session = URLSession(configuration: configuration)
    }

    /// Reads the web client's version and a visitor ID from the home page, as a browser would.
    func prepare() async {
        guard let url = URL(string: "https://www.youtube.com/?hl=en&gl=US") else { return }
        var request = URLRequest(url: url)
        request.setValue(NativeStreamRoute.safariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let (data, _) = try? await self.session.data(for: request) {
            let page = String(decoding: data, as: UTF8.self)
            if let version = Self.firstMatch(in: page, pattern: #""INNERTUBE_CLIENT_VERSION":"([0-9.]+)""#) {
                self.webVersion = version
            }
            self.webVisitorData = Self.firstMatch(in: page, pattern: #""VISITOR_DATA":"([^"]+)""#)
        }
        self.visitorData = await self.fetchVisitorID() ?? self.webVisitorData
        await self.readSignatureTimestamp()
        print("   web client version \(self.webVersion); visitor ID \(self.visitorData == nil ? "missing" : "given");"
            + " signature timestamp \(self.signatureTimestamp.map(String.init) ?? "missing")")
    }

    /// The player script's signature timestamp: a constant the web and TV clients must send, read
    /// from the script as text. Nothing in the script is run or deciphered.
    private(set) var signatureTimestamp: Int?

    private func readSignatureTimestamp() async {
        guard let url = URL(string: "https://www.youtube.com/iframe_api") else { return }
        var request = URLRequest(url: url)
        request.setValue(NativeStreamRoute.safariUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await self.session.data(for: request) else { return }
        let api = String(decoding: data, as: UTF8.self)
        guard let player = Self.firstMatch(in: api, pattern: #"player\\?/([0-9a-f]{8})\\?/"#),
              let scriptURL = URL(string: "https://www.youtube.com/s/player/\(player)/player_ias.vflset/en_US/base.js")
        else { return }
        var scriptRequest = URLRequest(url: scriptURL)
        scriptRequest.setValue(NativeStreamRoute.safariUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (script, _) = try? await self.session.data(for: scriptRequest) else { return }
        let text = String(decoding: script, as: UTF8.self)
        self.signatureTimestamp = (Self.firstMatch(in: text, pattern: #"signatureTimestamp[=:](\d+)"#)
            ?? Self.firstMatch(in: text, pattern: #"sts:(\d+)"#)).flatMap(Int.init)
    }

    private func fetchVisitorID() async -> String? {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let body: [String: Any] = ["context": ["client": ["clientName": "WEB", "clientVersion": self.webVersion, "hl": "en", "gl": "US"]]]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(NativeStreamRoute.safariUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await self.session.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return (json["responseContext"] as? [String: Any])?["visitorData"] as? String
    }

    /// Presents another visitor's data (the page's) in later player requests.
    func useVisitorData(_ visitorData: String) {
        self.visitorData = visitorData
    }

    /// A kilobyte at 90% of the route's best mp4 picture and AAC sound, without and with `pot`;
    /// and its HLS manifest's segment at 90%, without and with `/pot/<token>`.
    func tokenCheck(videoId: String, route: NativeStreamRoute, token: String) async -> String {
        let (_, json) = await self.playerResponse(videoId: videoId, route: route)
        guard let json else { return "no response" }
        let status = (json["playabilityStatus"] as? [String: Any])?["status"] as? String ?? "missing"
        guard let streaming = json["streamingData"] as? [String: Any] else { return status }
        var parts: [String] = [status]
        let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
        let picks: [(String, [String: Any]?)] = [
            ("video", adaptive.filter { ($0["mimeType"] as? String)?.contains("avc1") == true && $0["url"] != nil }
                .max { ($0["height"] as? Int ?? 0) < ($1["height"] as? Int ?? 0) }),
            ("audio", adaptive.filter { ($0["mimeType"] as? String)?.contains("mp4a") == true && $0["url"] != nil }
                .max { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) }),
        ]
        for (label, format) in picks {
            guard var format, let string = format["url"] as? String else { continue }
            let plain = await self.checkFile(format, userAgent: NativeStreamRoute.avPlayerUserAgent).1
            format["url"] = string + "&pot=" + token
            let withToken = await self.checkFile(format, userAgent: NativeStreamRoute.avPlayerUserAgent).1
            parts.append("\(label) 90% \(plain)→\(withToken) with pot")
        }
        if let manifest = streaming["hlsManifestUrl"] as? String {
            for (label, string) in [("HLS", manifest), ("HLS+pot", manifest.hasSuffix("/") ? manifest + "pot/" + token : manifest + "/pot/" + token)] {
                guard let url = URL(string: string) else { continue }
                var result = NativeStreamResult()
                await self.checkManifest(url, isLive: false, into: &result)
                parts.append("\(label) 90% \(result.hlsEndSegment)")
            }
        }
        return parts.joined(separator: ", ")
    }

    /// Where a plain file stops serving: the first refused byte offset, by bisection, and the
    /// playing time it corresponds to at the format's average bitrate.
    func cutoff(videoId: String, route: NativeStreamRoute) async -> String {
        let (_, json) = await self.playerResponse(videoId: videoId, route: route)
        let adaptive = (json?["streamingData"] as? [String: Any])?["adaptiveFormats"] as? [[String: Any]] ?? []
        var parts: [String] = []
        for (label, codec) in [("video", "avc1"), ("audio", "mp4a")] {
            guard let format = adaptive.filter({ ($0["mimeType"] as? String)?.contains(codec) == true && $0["url"] != nil })
                .max(by: { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) }),
                let string = format["url"] as? String, let url = URL(string: string),
                let length = Int(format["contentLength"] as? String ?? ""), length > 0
            else { continue }
            let agent = NativeStreamRoute.avPlayerUserAgent
            if await self.fetch(url, userAgent: agent, range: "bytes=\(length - 1024)-\(length - 1)").0 == 206 {
                parts.append("\(label): whole file serves (\(length / 1000) kB)")
                continue
            }
            var low = 0
            var high = length - 1024
            while high - low > 16384 {
                let middle = (low + high) / 2
                if await self.fetch(url, userAgent: agent, range: "bytes=\(middle)-\(middle + 1023)").0 == 206 {
                    low = middle
                } else {
                    high = middle
                }
            }
            let averageBitrate = Double(format["averageBitrate"] as? Int ?? format["bitrate"] as? Int ?? 1)
            let seconds = Double(high) * 8 / averageBitrate
            parts.append("\(label) \(format["qualityLabel"] as? String ?? "") itag \(format["itag"] as? Int ?? 0): refused from ≈\(high / 1000) kB of \(length / 1000) kB ≈ \(Int(seconds)) s")
        }
        return parts.joined(separator: "; ")
    }

    // MARK: Player responses

    /// The player response the route gives, with the HTTP status.
    func playerResponse(videoId: String, route: NativeStreamRoute) async -> (Int, [String: Any]?) {
        switch route.kind {
        case .innertube:
            await self.innertubePlayer(videoId: videoId, route: route)
        case .watchPage:
            await self.pagePlayer(
                url: "https://www.youtube.com/watch?v=\(videoId)&hl=en&gl=US&bpctr=9999999999&has_verified=1",
                route: route
            )
        case .embedPage:
            await self.pagePlayer(url: "https://www.youtube.com/embed/\(videoId)?hl=en", route: route)
        }
    }

    private func innertubePlayer(videoId: String, route: NativeStreamRoute) async -> (Int, [String: Any]?) {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { return (0, nil) }
        var client: [String: Any] = [
            "clientName": route.clientName,
            "clientVersion": route.clientVersion,
            "hl": "en",
            "gl": "US",
            "utcOffsetMinutes": 0,
        ]
        for (key, value) in route.extraClient {
            client[key] = value
        }
        if route.usesVisitorData, let visitorData = self.visitorData {
            client["visitorData"] = visitorData
        }
        var context: [String: Any] = ["client": client]
        if let embed = route.thirdPartyEmbedURL {
            context["thirdParty"] = ["embedUrl": embed]
        }
        var body: [String: Any] = [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": context,
        ]
        if route.clientName == "WEB" || route.clientName == "MWEB" || route.clientName.hasPrefix("TVHTML5") || route.clientName == "WEB_EMBEDDED_PLAYER" {
            // What the web player sends; without a signature timestamp some clients answer with
            // formats the player can't use.
            var playback: [String: Any] = ["html5Preference": "HTML5_PREF_WANTS"]
            if let signatureTimestamp = self.signatureTimestamp {
                playback["signatureTimestamp"] = signatureTimestamp
            }
            body["playbackContext"] = ["contentPlaybackContext": playback]
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(route.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(route.headerID, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(route.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        if route.usesVisitorData, let visitorData = self.visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        guard let (data, response) = try? await self.session.data(for: request) else { return (0, nil) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (status, try? JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func pagePlayer(url string: String, route: NativeStreamRoute) async -> (Int, [String: Any]?) {
        guard let url = URL(string: string) else { return (0, nil) }
        var request = URLRequest(url: url)
        request.setValue(route.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await self.session.data(for: request) else { return (0, nil) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let page = String(decoding: data, as: UTF8.self)
        // The watch page assigns `ytInitialPlayerResponse`; the embed page puts the response,
        // as a JSON string, in `"embedded_player_response"` or inside its ytcfg.
        for marker in ["var ytInitialPlayerResponse = ", "ytInitialPlayerResponse = "] {
            if let json = Self.jsonObject(after: marker, in: page) {
                return (status, json)
            }
        }
        if let encoded = Self.firstMatch(in: page, pattern: #""embedded_player_response":"((?:[^"\\]|\\.)*)""#),
           let decoded = try? JSONSerialization.jsonObject(with: Data("\"\(encoded)\"".utf8), options: .fragmentsAllowed) as? String,
           let json = try? JSONSerialization.jsonObject(with: Data(decoded.utf8)) as? [String: Any]
        {
            return (status, json)
        }
        return (status, nil)
    }

    // MARK: Checking a response

    func check(videoId: String, route: NativeStreamRoute) async -> NativeStreamResult {
        var result = NativeStreamResult()
        let (http, json) = await self.playerResponse(videoId: videoId, route: route)
        result.http = http
        guard let json else {
            result.status = http == 200 ? "no response" : "HTTP \(http)"
            return result
        }
        let playability = json["playabilityStatus"] as? [String: Any]
        result.status = playability?["status"] as? String ?? "missing"
        result.reason = (playability?["reason"] as? String).map { String($0.prefix(70)) }
        let details = json["videoDetails"] as? [String: Any]
        result.isLive = details?["isLive"] as? Bool ?? false
        result.lengthSeconds = Int(details?["lengthSeconds"] as? String ?? "") ?? 0

        guard let streaming = json["streamingData"] as? [String: Any] else { return result }
        result.expiresInSeconds = Int(streaming["expiresInSeconds"] as? String ?? "") ?? 0
        result.hasSABR = streaming["serverAbrStreamingUrl"] != nil
        result.hasDASH = streaming["dashManifestUrl"] != nil
        let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
        result.adaptive = adaptive.count
        result.adaptivePlain = adaptive.count { $0["url"] != nil }
        result.adaptiveCiphered = adaptive.count { $0["signatureCipher"] != nil || $0["cipher"] != nil }
        result.adaptiveWithN = adaptive.count { format in
            guard let string = format["url"] as? String, let components = URLComponents(string: string) else { return false }
            return components.queryItems?.contains { $0.name == "n" } == true
        }
        let muxed = streaming["formats"] as? [[String: Any]] ?? []
        result.muxedPlain = muxed.count { $0["url"] != nil }

        if let manifest = streaming["hlsManifestUrl"] as? String, let manifestURL = URL(string: manifest) {
            result.hasHLS = true
            await self.checkManifest(manifestURL, isLive: result.isLive, into: &result)
        }
        // Plain files: the best mp4 picture and the best AAC sound.
        let video = adaptive
            .filter { ($0["mimeType"] as? String)?.contains("avc1") == true && $0["url"] != nil }
            .max { ($0["height"] as? Int ?? 0) < ($1["height"] as? Int ?? 0) }
        let audio = adaptive
            .filter { ($0["mimeType"] as? String)?.contains("mp4a") == true && $0["url"] != nil }
            .max { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) }
        if let video {
            (result.videoStart, result.videoEnd) = await self.checkFile(video, userAgent: NativeStreamRoute.avPlayerUserAgent)
        }
        if let audio {
            (result.audioStart, result.audioEnd) = await self.checkFile(audio, userAgent: NativeStreamRoute.avPlayerUserAgent)
        }
        if let format = muxed.first(where: { $0["url"] != nil }) {
            result.muxedEnd = await self.checkFile(format, userAgent: NativeStreamRoute.avPlayerUserAgent).1
        }
        if result.videoEnd == 206, let video {
            result.midMegabyteKBps = await self.megabyteSpeed(video)
        }
        return result
    }

    func fetch(_ url: URL, userAgent: String, range: String? = nil) async -> (Int, Data) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let range {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        guard let (data, response) = try? await self.session.data(for: request) else { return (0, Data()) }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    func checkManifest(_ manifestURL: URL, isLive: Bool, into result: inout NativeStreamResult) async {
        // AVPlayer fetches the playlists and segments with its own user agent.
        let agent = NativeStreamRoute.avPlayerUserAgent
        let (masterStatus, master) = await self.fetch(manifestURL, userAgent: agent)
        result.hlsMaster = masterStatus
        let lines = String(decoding: master, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        var variants: [(height: Int, bandwidth: Int, uri: String)] = []
        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") && index + 1 < lines.count {
            let attributes = nativeHLSAttributes(in: line)
            let height = attributes["RESOLUTION"]?.split(separator: "x").last.flatMap { Int($0) } ?? 0
            variants.append((height, Int(attributes["BANDWIDTH"] ?? "") ?? 0, lines[index + 1]))
        }
        result.hlsVariants = variants.count
        result.hlsTopHeight = variants.map(\.height).max() ?? 0
        result.hlsAudioRenditions = lines.count { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }
        result.hlsSubtitles = lines.count { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=SUBTITLES") }
        // A middling variant: the end segment's speed then says whether the stream keeps up.
        let sorted = variants.sorted { $0.bandwidth < $1.bandwidth }
        guard let variant = sorted.first(where: { $0.height >= 360 }) ?? sorted.first,
              let playlistURL = URL(string: variant.uri, relativeTo: manifestURL)?.absoluteURL
        else { return }
        let (_, playlist) = await self.fetch(playlistURL, userAgent: agent)
        let segments = String(decoding: playlist, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }
        result.hlsSegments = segments.count
        guard !segments.isEmpty else { return }
        if let first = URL(string: segments[0], relativeTo: playlistURL)?.absoluteURL {
            result.hlsStartSegment = await self.fetch(first, userAgent: agent, range: "bytes=0-1023").0
        }
        let endIndex = isLive ? segments.count - 1 : min(segments.count - 1, segments.count * 9 / 10)
        if let end = URL(string: segments[endIndex], relativeTo: playlistURL)?.absoluteURL {
            let started = Date()
            let (status, bytes) = await self.fetch(end, userAgent: agent)
            result.hlsEndSegment = status
            let seconds = Date().timeIntervalSince(started)
            if status == 200, seconds > 0 {
                result.hlsEndSegmentKBps = Int(Double(bytes.count) / 1024 / seconds)
            }
        }
    }

    /// The statuses of a kilobyte at 10% and at 90% of a plain file.
    func checkFile(_ format: [String: Any], userAgent: String) async -> (Int, Int) {
        guard let string = format["url"] as? String, let url = URL(string: string) else { return (0, 0) }
        let length = Int(format["contentLength"] as? String ?? "") ?? 0
        guard length > 4096 else {
            // No length (a live stream's files): only the start can be asked for.
            return await (self.fetch(url, userAgent: userAgent, range: "bytes=0-1023").0, 0)
        }
        let start = await self.fetch(url, userAgent: userAgent, range: "bytes=\(length / 10)-\(length / 10 + 1023)").0
        let end = await self.fetch(url, userAgent: userAgent, range: "bytes=\(length * 9 / 10)-\(length * 9 / 10 + 1023)").0
        return (start, end)
    }

    /// The speed of a megabyte from the middle of a plain file, in KB/s: a throttled stream
    /// (an undeciphered `n` parameter) serves slower than it plays.
    private func megabyteSpeed(_ format: [String: Any]) async -> Int {
        guard let string = format["url"] as? String, let url = URL(string: string) else { return 0 }
        let length = Int(format["contentLength"] as? String ?? "") ?? 0
        guard length > 3_000_000 else { return 0 }
        let started = Date()
        let (status, data) = await self.fetch(url, userAgent: NativeStreamRoute.avPlayerUserAgent, range: "bytes=\(length / 2)-\(length / 2 + 1_048_575)")
        let seconds = Date().timeIntervalSince(started)
        guard status == 206, seconds > 0 else { return 0 }
        return Int(Double(data.count) / 1024 / seconds)
    }

    // MARK: Text helpers

    static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    /// The JSON object that starts right after `marker`, found by matching braces outside strings.
    static func jsonObject(after marker: String, in text: String) -> [String: Any]? {
        guard let markerRange = text.range(of: marker) else { return nil }
        let bytes = Array(text[markerRange.upperBound...].utf8)
        guard bytes.first == UInt8(ascii: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        for (index, byte) in bytes.enumerated() {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "}"):
                depth -= 1
                if depth == 0 {
                    return try? JSONSerialization.jsonObject(with: Data(bytes[0 ... index])) as? [String: Any]
                }
            default: break
            }
        }
        return nil
    }
}

/// The `KEY=value` pairs of an HLS tag line; a quoted value may hold commas.
func nativeHLSAttributes(in line: String) -> [String: String] {
    guard let colon = line.firstIndex(of: ":") else { return [:] }
    var attributes: [String: String] = [:]
    var key = ""
    var value = ""
    var readingValue = false
    var quoted = false
    for character in line[line.index(after: colon)...] + "," {
        if character == "\"" {
            quoted.toggle()
        } else if character == ",", !quoted {
            if !key.isEmpty {
                attributes[key] = value
            }
            (key, value, readingValue) = ("", "", false)
        } else if character == "=", !readingValue {
            readingValue = true
        } else if readingValue {
            value.append(character)
        } else {
            key.append(character)
        }
    }
    return attributes
}

// MARK: - Commands

/// `streams <videoId> [route]`: every route (or one) for one video, in detail.
func exploreNativeStreams(videoId: String, routeName: String?) async {
    let prober = NativeStreamProber()
    print("📡 Native streams for \(videoId), signed out")
    await prober.prepare()
    let routes = NativeStreamRoute.all(webVersion: prober.webVersion).filter { routeName == nil || $0.name == routeName }
    for route in routes {
        let result = await prober.check(videoId: videoId, route: route)
        print("\n• \(route.name): HTTP \(result.http) \(result.status)\(result.reason.map { " — \($0)" } ?? "")")
        print("   verdict: \(result.verdict); live=\(result.isLive) length=\(result.lengthSeconds)s expires=\(result.expiresInSeconds)s")
        print("   hls=\(result.hasHLS) sabr=\(result.hasSABR) dash=\(result.hasDASH) adaptive=\(result.adaptive)"
            + " plain=\(result.adaptivePlain) ciphered=\(result.adaptiveCiphered) withN=\(result.adaptiveWithN) muxedPlain=\(result.muxedPlain)")
        if result.hasHLS {
            print("   HLS: master \(result.hlsMaster), \(result.hlsVariants) variants (top \(result.hlsTopHeight)p),"
                + " \(result.hlsAudioRenditions) audio, \(result.hlsSubtitles) subtitles; media playlist \(result.hlsSegments) segments;"
                + " first segment \(result.hlsStartSegment), segment at 90% \(result.hlsEndSegment) (\(result.hlsEndSegmentKBps) KB/s)")
        }
        if result.videoStart != 0 || result.audioStart != 0 || result.muxedEnd != 0 {
            print("   files: video 10%→\(result.videoStart) 90%→\(result.videoEnd); audio 10%→\(result.audioStart) 90%→\(result.audioEnd);"
                + " 360p muxed 90%→\(result.muxedEnd); mid MB \(result.midMegabyteKBps) KB/s")
        }
    }
}

/// `stream-cutoff <videoId> …`: where the signed-out native clients' plain files stop serving.
func exploreNativeStreamCutoff(videoIds: [String]) async {
    let prober = NativeStreamProber()
    print("📡 Where plain files stop serving, signed out")
    await prober.prepare()
    for videoId in videoIds {
        for route in NativeStreamRoute.all(webVersion: prober.webVersion) where ["ios", "android_vr"].contains(route.name) {
            await print("   \(videoId) \(route.name): \(prober.cutoff(videoId: videoId, route: route))")
        }
    }
}

/// `stream-live-soak <videoId> [seconds] [route]`: plays a live HLS stream the way AVPlayer would,
/// without decoding: refreshes the media playlist every target duration and downloads each new
/// segment, for `seconds` (default 180). Says whether the stream keeps serving past the first minute.
func exploreNativeLiveSoak(videoId: String, seconds: Double, routeName: String) async {
    let prober = NativeStreamProber()
    print("📡 Live HLS soak for \(videoId) on \(routeName), signed out, \(Int(seconds)) s")
    await prober.prepare()
    guard let route = NativeStreamRoute.all(webVersion: prober.webVersion).first(where: { $0.name == routeName }) else {
        print("❌ Unknown route \(routeName)")
        return
    }
    let (http, response) = await prober.playerResponse(videoId: videoId, route: route)
    guard let streaming = response?["streamingData"] as? [String: Any],
          let manifest = (streaming["hlsManifestUrl"] as? String).flatMap(URL.init(string:))
    else {
        let status = (response?["playabilityStatus"] as? [String: Any])?["status"] as? String ?? "-"
        print("❌ No HLS manifest (HTTP \(http), \(status))")
        return
    }
    let agent = NativeStreamRoute.avPlayerUserAgent
    let (masterStatus, master) = await prober.fetch(manifest, userAgent: agent)
    let lines = String(decoding: master, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    var variants: [(height: Int, uri: String)] = []
    for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") && index + 1 < lines.count {
        let height = nativeHLSAttributes(in: line)["RESOLUTION"]?.split(separator: "x").last.flatMap { Int($0) } ?? 0
        variants.append((height, lines[index + 1]))
    }
    // The variant a 720p window would take.
    guard let variant = variants.filter({ $0.height <= 720 }).max(by: { $0.height < $1.height }) ?? variants.first,
          let playlistURL = URL(string: variant.uri, relativeTo: manifest)?.absoluteURL
    else {
        print("❌ Master \(masterStatus) without variants")
        return
    }
    print("   master \(masterStatus), \(variants.count) variants, soaking \(variant.height)p")
    let started = Date()
    var fetched = Set<String>()
    var mediaSeconds = 0.0
    var failures = 0
    var firstFailure: Double?
    while Date().timeIntervalSince(started) < seconds {
        let (status, playlist) = await prober.fetch(playlistURL, userAgent: agent)
        let elapsed = Date().timeIntervalSince(started)
        guard status == 200 else {
            print(String(format: "   +%5.1f s playlist HTTP %d", elapsed, status))
            failures += 1
            firstFailure = firstFailure ?? elapsed
            try? await Task.sleep(for: .seconds(2))
            continue
        }
        let text = String(decoding: playlist, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        let target = text.first { $0.hasPrefix("#EXT-X-TARGETDURATION:") }
            .flatMap { Double($0.dropFirst("#EXT-X-TARGETDURATION:".count)) } ?? 5
        let segmentLines = text.filter { !$0.hasPrefix("#") && !$0.isEmpty }
        if fetched.isEmpty {
            // A player joining the stream starts three segments from the live edge.
            fetched.formUnion(segmentLines.dropLast(3))
            print("   playlist: \(segmentLines.count) segments, target \(Int(target)) s")
        }
        var duration = target
        for line in text {
            if line.hasPrefix("#EXTINF:") {
                duration = Double(line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? "") ?? target
                continue
            }
            guard !line.hasPrefix("#"), !line.isEmpty, !fetched.contains(line),
                  let url = URL(string: line, relativeTo: playlistURL)?.absoluteURL
            else { continue }
            fetched.insert(line)
            let (segmentStatus, data) = await prober.fetch(url, userAgent: agent)
            if segmentStatus == 200 {
                mediaSeconds += duration
            } else {
                failures += 1
                firstFailure = firstFailure ?? Date().timeIntervalSince(started)
            }
            print(String(format: "   +%5.1f s segment HTTP %d, %d KB, %.0f s of media so far",
                         Date().timeIntervalSince(started), segmentStatus, data.count / 1024, mediaSeconds))
        }
        try? await Task.sleep(for: .seconds(target))
    }
    let verdict = firstFailure.map { String(format: "first failure at +%.0f s", $0) } ?? "no failures"
    print("   done: \(Int(mediaSeconds)) s of media in \(Int(Date().timeIntervalSince(started))) s, \(failures) failures, \(verdict)")
}

/// `stream-coverage [label:]<videoId> …`: one row per video, one verdict per route.
func exploreNativeStreamCoverage(arguments: [String], routeFilter: Set<String>?) async {
    let prober = NativeStreamProber()
    print("📡 Native stream coverage, signed out, \(arguments.count) videos")
    await prober.prepare()
    let routes = NativeStreamRoute.all(webVersion: prober.webVersion).filter { routeFilter?.contains($0.name) ?? true }
    var tally: [String: Int] = [:]
    for argument in arguments {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        let (label, videoId) = parts.count == 2 ? (parts[0], parts[1]) : ("", parts[0])
        var cells: [String] = []
        for route in routes {
            let result = await prober.check(videoId: videoId, route: route)
            let extra = result.hasHLS ? " \(result.hlsTopHeight)p" : ""
            cells.append("\(route.name)=\(result.verdict)\(extra)")
            if result.verdict == "HLS full" || result.verdict == "files full" {
                tally[route.name, default: 0] += 1
            }
            if result.status != "OK", let reason = result.reason {
                cells[cells.count - 1] += " [\(reason.prefix(40))]"
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        print("\(label.isEmpty ? "" : "\(label) ")\(videoId): " + cells.joined(separator: " | "))
    }
    print("\nPlays fully (HLS full or files full), of \(arguments.count):")
    for route in routes {
        print("   \(route.name): \(tally[route.name, default: 0])")
    }
}
