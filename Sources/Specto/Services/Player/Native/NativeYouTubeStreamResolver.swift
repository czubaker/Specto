import Foundation

// MARK: - NativeYouTubeStream

/// A stream of a video that `AVPlayer` opens as it is: an HLS manifest.
struct NativeYouTubeStream: Sendable {
    let videoId: String
    let manifestURL: URL
    let isLive: Bool
    let duration: Double
    /// The InnerTube client that gave the manifest.
    let client: String
    /// The storyboard spec the ambient backdrop reads, when the response has one.
    let storyboardSpec: String?
}

// MARK: - NativeYouTubeStreamResolver

/// PROTOTYPE (`SPECTO_PLAYER=native`, not for merging): finds an HLS manifest for a video without
/// a web page, signed out, the way the iPhone app does (`YouTubeStreamResolver` in the iOS port).
///
/// Measured 2026-12-10 with `api-explorer stream-coverage` on 22 varied public videos: `IOS`
/// lists a manifest for 1 (`dQw4w9WgXcQ`), `ANDROID_VR` for 2 (a live stream and a finished
/// one). Every other answer has only plain files, which YouTube stops serving about a minute into
/// the media without its attestation token. So this is a fast path for a few videos; everything
/// else falls back to the web player.
struct NativeYouTubeStreamResolver: Sendable {
    private struct Profile {
        let name: String
        let version: String
        let headerID: String
        let userAgent: String
        let extra: [String: any Sendable]
        let needsVisitorData: Bool
    }

    private static let profiles = [
        Profile(
            name: "IOS", version: "20.10.4", headerID: "5",
            userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"],
            needsVisitorData: false
        ),
        Profile(
            name: "ANDROID_VR", version: "1.65.10", headerID: "28",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            extra: ["deviceMake": "Oculus", "deviceModel": "Quest 3", "androidSdkVersion": 32, "osName": "Android", "osVersion": "12L"],
            needsVisitorData: true
        ),
    ]

    private let session: URLSession

    init() {
        // No cookie store: nothing of the web session rides along. `SOCS=CAI` goes in by hand so
        // EU requests skip the consent page.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        self.session = URLSession(configuration: configuration)
    }

    /// The first manifest any profile gives, or nil when none does (the web player then plays).
    func resolve(videoId: String, language: String = "en") async -> NativeYouTubeStream? {
        var visitorData: String?
        for profile in Self.profiles {
            if Task.isCancelled {
                return nil
            }
            if profile.needsVisitorData, visitorData == nil {
                visitorData = await self.visitorData(profile: profile)
            }
            if let stream = await self.stream(videoId: videoId, profile: profile, language: language, visitorData: visitorData) {
                return stream
            }
        }
        return nil
    }

    private func stream(videoId: String, profile: Profile, language: String, visitorData: String?) async -> NativeYouTubeStream? {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { return nil }
        var client: [String: Any] = [
            "clientName": profile.name, "clientVersion": profile.version, "hl": language, "gl": "US",
        ]
        for (key, value) in profile.extra {
            client[key] = value
        }
        if let visitorData {
            client["visitorData"] = visitorData
        }
        let body: [String: Any] = [
            "videoId": videoId, "contentCheckOk": true, "racyCheckOk": true, "context": ["client": client],
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(profile.headerID, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(profile.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
        if let visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        guard let (data, response) = try? await self.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["playabilityStatus"] as? [String: Any])?["status"] as? String == "OK",
              let streaming = json["streamingData"] as? [String: Any],
              let manifest = (streaming["hlsManifestUrl"] as? String).flatMap(URL.init(string:))
        else { return nil }
        let details = json["videoDetails"] as? [String: Any]
        let storyboard = ((json["storyboards"] as? [String: Any])?["playerStoryboardSpecRenderer"] as? [String: Any])?["spec"] as? String
        return NativeYouTubeStream(
            videoId: videoId,
            manifestURL: manifest,
            isLive: details?["isLive"] as? Bool ?? false,
            duration: Double(details?["lengthSeconds"] as? String ?? "") ?? 0,
            client: profile.name,
            storyboardSpec: storyboard
        )
    }

    private func visitorData(profile: Profile) async -> String? {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let client: [String: Any] = ["clientName": profile.name, "clientVersion": profile.version, "hl": "en", "gl": "US"]
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["context": ["client": client]])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await self.session.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return (json["responseContext"] as? [String: Any])?["visitorData"] as? String
    }
}
