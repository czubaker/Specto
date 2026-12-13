import Foundation

// MARK: - YouTubeDirectStreamParser

/// Reads a `player` response of YouTube's `IOS` client for a stream `AVPlayer` can open.
///
/// Response shape verified 2026-12-02 with `swift run api-explorer streams <videoId>`
/// (docs/api-discovery.md).
enum YouTubeDirectStreamParser {
    static func stream(fromPlayer data: [String: Any], videoId: String) throws -> YouTubeDirectStream {
        let playability = data["playabilityStatus"] as? [String: Any]
        guard playability?["status"] as? String == "OK" else {
            throw YouTubeDirectStreamError.notPlayable(reason: Self.reason(from: playability))
        }
        guard let streamingData = data["streamingData"] as? [String: Any],
              let manifest = streamingData["hlsManifestUrl"] as? String,
              let manifestURL = URL(string: manifest),
              Self.isYouTubeMediaURL(manifestURL)
        else {
            throw YouTubeDirectStreamError.noStream
        }

        let details = data["videoDetails"] as? [String: Any]
        let isLive = details?["isLive"] as? Bool ?? false
        let seconds = (details?["lengthSeconds"] as? String).flatMap(TimeInterval.init)
        return YouTubeDirectStream(
            videoId: videoId,
            title: details?["title"] as? String,
            channelName: details?["author"] as? String,
            duration: isLive ? nil : seconds.flatMap { $0 > 0 ? $0 : nil },
            isLive: isLive,
            manifestURL: manifestURL,
            storyboardSpec: Self.storyboardSpec(from: data)
        )
    }

    private static func storyboardSpec(from data: [String: Any]) -> String? {
        let storyboards = data["storyboards"] as? [String: Any]
        let renderer = storyboards?["playerStoryboardSpecRenderer"] as? [String: Any]
        return (renderer?["spec"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// YouTube's sentence for why the video won't play, when it gives one.
    private static func reason(from playability: [String: Any]?) -> String? {
        if let reason = playability?["reason"] as? String, !reason.isEmpty {
            return reason
        }
        let messages = playability?["messages"] as? [String]
        return messages?.first { !$0.isEmpty }
    }

    /// Only HTTPS URLs on YouTube's own media hosts are handed to the player.
    static func isYouTubeMediaURL(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["googlevideo.com", "youtube.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

// MARK: - HLSMultivariantPlaylistParser

/// Reads the sound-only playlists out of an HLS master playlist.
enum HLSMultivariantPlaylistParser {
    /// The manifest's audio renditions, full-rate ones first and otherwise in the manifest's order.
    static func audioRenditions(in manifest: String) -> [HLSAudioRendition] {
        let lines = manifest.split(whereSeparator: \.isNewline).map(String.init)

        // A variant names its audio group and codecs; that is the only place the manifest says
        // which group is the full-rate AAC (mp4a.40.2) and which the low-rate one (mp4a.40.5).
        var highQualityGroups = Set<String>()
        for line in lines where line.hasPrefix("#EXT-X-STREAM-INF:") {
            let attributes = Self.attributes(in: line)
            if let group = attributes["AUDIO"], attributes["CODECS"]?.contains("mp4a.40.2") == true {
                highQualityGroups.insert(group)
            }
        }

        let renditions: [HLSAudioRendition] = lines.compactMap { line in
            guard line.hasPrefix("#EXT-X-MEDIA:") else { return nil }
            let attributes = Self.attributes(in: line)
            guard attributes["TYPE"] == "AUDIO",
                  let uri = attributes["URI"],
                  let url = URL(string: uri),
                  YouTubeDirectStreamParser.isYouTubeMediaURL(url),
                  let group = attributes["GROUP-ID"]
            else { return nil }
            return HLSAudioRendition(
                url: url,
                groupID: group,
                name: attributes["NAME"],
                language: attributes["LANGUAGE"],
                isDefault: attributes["DEFAULT"] == "YES",
                isHighQuality: highQualityGroups.contains(group)
            )
        }
        return renditions.filter(\.isHighQuality) + renditions.filter { !$0.isHighQuality }
    }

    /// The picture heights of the manifest's variants, the tallest first, each once.
    static func videoHeights(in manifest: String) -> [Int] {
        var heights = Set<Int>()
        for line in manifest.split(whereSeparator: \.isNewline) where line.hasPrefix("#EXT-X-STREAM-INF:") {
            // RESOLUTION=1920x1080
            guard let resolution = Self.attributes(in: String(line))["RESOLUTION"],
                  let height = resolution.split(separator: "x").last.flatMap({ Int($0) }),
                  height > 0
            else { continue }
            heights.insert(height)
        }
        return heights.sorted(by: >)
    }

    /// The `KEY=value` pairs after a tag's colon. Values may be quoted and then may hold commas.
    static func attributes(in line: String) -> [String: String] {
        guard let colon = line.firstIndex(of: ":") else { return [:] }
        var attributes: [String: String] = [:]
        var key = ""
        var value = ""
        var readingValue = false
        var quoted = false

        func store() {
            let name = key.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                attributes[name] = value
            }
            key = ""
            value = ""
            readingValue = false
        }

        for character in line[line.index(after: colon)...] {
            if character == "\"" {
                quoted.toggle()
            } else if character == ",", !quoted {
                store()
            } else if character == "=", !readingValue {
                readingValue = true
            } else if readingValue {
                value.append(character)
            } else {
                key.append(character)
            }
        }
        store()
        return attributes
    }
}
