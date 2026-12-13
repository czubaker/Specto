import Foundation

// MARK: - Watch report probe

/// `watch-report <videoId>`: the addresses a `player` answer names for telling YouTube that the
/// video is being watched (`playbackTracking`), which is how a video lands in an account's watch
/// history. Asks as the signed-out `IOS` client and, where the app's cookies can be read, as the
/// signed-in `WEB` client the app's own `YouTubeClient` is (with `--youtube`). Read-only:
/// nothing is reported.
///
/// The addresses carry tokens of the session they were made for, so only their shape is
/// printed: host, path and the names of the parameters, with the values of `el` (where the
/// video plays) and `len` (its length).
func exploreWatchReport(videoId: String) async {
    print("📡 Watch report addresses for \(videoId)")

    print("\n   As the IOS client, signed out:")
    do {
        let json = try await signedOutIOSPlayerAnswer(videoId: videoId)
        printWatchReportAddresses(inPlayer: json)
    } catch {
        print("   ❌ \(error.localizedDescription)")
    }

    // `--youtube` asks YouTube's `WEB` client, as the app's `YouTubeClient` does; without it
    // the request is YouTube Music's.
    print("\n   As the \(youtubeMode ? "WEB" : "WEB_REMIX") client, signed in:")
    guard loadCookiesFromAppBackup() != nil else {
        print("   ❌ no cookies found (sign in to the Specto app on this Mac)")
        return
    }
    do {
        let (json, statusCode) = try await makeRequest(endpoint: "player", body: ["videoId": videoId], authenticated: true)
        print("   player: HTTP \(statusCode)")
        printWatchReportAddresses(inPlayer: json)
    } catch {
        print("   ❌ \(error.localizedDescription)")
    }
}

private func printWatchReportAddresses(inPlayer json: [String: Any]) {
    let playability = json["playabilityStatus"] as? [String: Any]
    print("   playabilityStatus.status: \(playability?["status"] as? String ?? "missing")")
    if let reason = playability?["reason"] as? String {
        print("   playabilityStatus.reason: \(reason)")
    }
    let tracking = json["playbackTracking"] as? [String: Any] ?? [:]
    print("   playbackTracking keys: \(tracking.keys.sorted().joined(separator: ", "))")
    for key in tracking.keys.sorted() {
        guard let entry = tracking[key] as? [String: Any], let base = entry["baseUrl"] as? String,
              let components = URLComponents(string: base)
        else {
            print("     • \(key): no baseUrl")
            continue
        }
        let items = components.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value ?? "-" }
        let otherKeys = entry.keys.filter { $0 != "baseUrl" }.sorted().joined(separator: ", ")
        print("     • \(key): \(components.scheme ?? "?")://\(components.host ?? "?")\(components.path)")
        print("       parameters: \(items.map(\.name).joined(separator: ", "))")
        print("       el=\(value("el")) len=\(value("len")); beside baseUrl: \(otherKeys.isEmpty ? "nothing" : otherKeys)")
    }
}

/// The `player` answer YouTube gives its `IOS` client without an account, asked the way the
/// app's `YouTubeStreamResolver` asks.
private func signedOutIOSPlayerAnswer(videoId: String) async throws -> [String: Any] {
    let clientVersion = "20.10.4"
    let userAgent = "com.google.ios.youtube/\(clientVersion) (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
    var clientContext: [String: Any] = [
        "clientName": "IOS", "clientVersion": clientVersion,
        "deviceMake": "Apple", "deviceModel": "iPhone16,2",
        "osName": "iPhone", "osVersion": "18.3.2.22D82",
        "hl": "en", "gl": "US",
    ]
    let session = URLSession(configuration: .ephemeral)

    func post(_ path: String, body: [String: Any], visitorData: String?) async throws -> (Data, Int) {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/\(path)?prettyPrint=false") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("5", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        if let visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // A signed-out visitor's ID, as YouTube hands one to any first request.
    if let (visitorBytes, _) = try? await post("visitor_id", body: ["context": ["client": clientContext]], visitorData: nil),
       let visitorJSON = try? JSONSerialization.jsonObject(with: visitorBytes) as? [String: Any],
       let visitorData = (visitorJSON["responseContext"] as? [String: Any])?["visitorData"] as? String
    {
        clientContext["visitorData"] = visitorData
    }
    let body: [String: Any] = [
        "videoId": videoId,
        "contentCheckOk": true,
        "racyCheckOk": true,
        "context": ["client": clientContext],
    ]
    let (data, statusCode) = try await post("player", body: body, visitorData: clientContext["visitorData"] as? String)
    print("   player: HTTP \(statusCode), \(data.count) bytes")
    return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
}
