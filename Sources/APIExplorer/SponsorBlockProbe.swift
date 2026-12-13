import CryptoKit
import Foundation

// MARK: - SponsorBlock probe

/// `sponsorblock <videoId>`: asks SponsorBlock (sponsor.ajay.app) which parts of a video its
/// community marked, the private way the iPhone app asks: by the first four characters of the
/// video ID's SHA-256, so the server never learns which video is being watched. Read-only, no
/// account involved.
func exploreSponsorBlock(videoId: String) async {
    let hash = SHA256.hash(data: Data(videoId.utf8)).map { String(format: "%02x", $0) }.joined()
    let prefix = String(hash.prefix(4))
    let categories = ["sponsor", "selfpromo", "interaction", "intro", "outro", "preview", "music_offtopic", "filler"]
    var components = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(prefix)")
    components?.queryItems = [
        URLQueryItem(name: "categories", value: "[" + categories.map { "\"\($0)\"" }.joined(separator: ",") + "]"),
        URLQueryItem(name: "actionTypes", value: "[\"skip\"]"),
    ]
    guard let url = components?.url else { return }
    print("📡 SponsorBlock for \(videoId), asked by hash prefix \(prefix)")
    do {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        print("   HTTP \(status), \(data.count) bytes")
        guard status == 200, let videos = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            print("   (404 means no video with this prefix has marked parts)")
            return
        }
        print("   videos sharing the prefix: \(videos.count)")
        guard let video = videos.first(where: { $0["videoID"] as? String == videoId }) else {
            print("   none of them is \(videoId): no marked parts")
            return
        }
        print("   keys of a video: \((video.keys.sorted()).joined(separator: ", "))")
        let segments = video["segments"] as? [[String: Any]] ?? []
        print("   segments: \(segments.count)")
        if let first = segments.first {
            print("   keys of a segment: \(first.keys.sorted().joined(separator: ", "))")
        }
        for segment in segments.prefix(12) {
            let range = (segment["segment"] as? [Double] ?? []).map { String(format: "%.1f", $0) }.joined(separator: " – ")
            print("     • \(segment["category"] as? String ?? "?") [\(segment["actionType"] as? String ?? "?")] \(range)"
                + " votes=\(segment["votes"] as? Int ?? 0) locked=\(segment["locked"] as? Int ?? 0)"
                + " videoDuration=\(segment["videoDuration"] as? Double ?? 0)")
        }
    } catch {
        print("❌ Error: \(error.localizedDescription)")
    }
}
