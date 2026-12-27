import Foundation
import SpectoDownloadCore

// MARK: - StreamsProbeOptions

/// How `streams` varies its request, to find which part of it decides what YouTube answers.
struct StreamsProbeOptions {
    /// Whether the request carries a signed-out visitor's ID, as the probe always did.
    /// `YouTubeStreamResolver` in the app sends none.
    var sendsVisitorID = true
    /// The `hl` value. The app sends the content language.
    var language = "en"
    /// A client version other than the one the app sends.
    var clientVersion: String?
    /// Stops once the answer says whether there is a manifest, which makes a run over many
    /// videos a single request each (two with the visitor ID).
    var isBrief = false
}

/// `streams <videoId>`: asks `player` as YouTube's `IOS` client, signed out, and reports whether
/// the answer carries a stream `AVPlayer` can open: the HLS manifest, its sound-only playlists,
/// and whether a segment actually downloads. This is what the Apple Watch app plays from
/// (`YouTubeStreamResolver`). Stream URLs carry the caller's IP address, so none is printed.
func exploreStreams(videoId: String, client: String = "ios", options: StreamsProbeOptions = StreamsProbeOptions()) async {
    // Kept in step with `YouTubeStreamResolver.Profile` in the app. `android_vr` is the other
    // client known to answer a signed-out request with plain file URLs.
    let isVR = client == "android_vr"
    let clientVersion = options.clientVersion ?? (isVR ? "1.65.10" : "20.10.4")
    let userAgent = isVR
        ? "com.google.android.apps.youtube.vr.oculus/\(clientVersion) (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
        : "com.google.ios.youtube/\(clientVersion) (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
    var clientContext: [String: Any] = isVR
        ? [
            "clientName": "ANDROID_VR", "clientVersion": clientVersion,
            "deviceMake": "Oculus", "deviceModel": "Quest 3",
            "androidSdkVersion": 32, "osName": "Android", "osVersion": "12L",
            "hl": options.language, "gl": "US",
        ]
        : [
            "clientName": "IOS", "clientVersion": clientVersion,
            "deviceMake": "Apple", "deviceModel": "iPhone16,2",
            "osName": "iPhone", "osVersion": "18.3.2.22D82",
            "hl": options.language, "gl": "US",
        ]
    let session = URLSession(configuration: .ephemeral)

    func fetch(_ url: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    print("📡 Streams for \(videoId) (\(isVR ? "ANDROID_VR" : "IOS") \(clientVersion), hl=\(options.language), signed out)")
    do {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { return }
        // A signed-out visitor's ID, as YouTube hands one to any first request. Some clients are
        // told to sign in unless the request carries one.
        var visitorData: String?
        if options.sendsVisitorID, let visitorURL = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false") {
            var visitorRequest = URLRequest(url: visitorURL)
            visitorRequest.httpMethod = "POST"
            visitorRequest.httpBody = try JSONSerialization.data(withJSONObject: ["context": ["client": clientContext]])
            visitorRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            visitorRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            if let (visitorBytes, _) = try? await session.data(for: visitorRequest),
               let visitorJSON = try? JSONSerialization.jsonObject(with: visitorBytes) as? [String: Any]
            {
                visitorData = (visitorJSON["responseContext"] as? [String: Any])?["visitorData"] as? String
            }
        }
        print("   visitor ID: \(options.sendsVisitorID ? (visitorData == nil ? "none given" : "given") : "not asked for")")
        if let visitorData {
            clientContext["visitorData"] = visitorData
        }
        let body: [String: Any] = [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": ["client": clientContext],
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(isVR ? "28" : "5", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        if let visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        let (data, response) = try await session.data(for: request)
        print("   player: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0), \(data.count) bytes")
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            print("   ❌ Not a JSON object")
            return
        }

        let playability = json["playabilityStatus"] as? [String: Any]
        print("   playabilityStatus.status: \(playability?["status"] as? String ?? "missing")")
        if let reason = playability?["reason"] as? String {
            print("   playabilityStatus.reason: \(reason)")
        }
        let details = json["videoDetails"] as? [String: Any]
        print("   videoDetails: lengthSeconds=\(details?["lengthSeconds"] as? String ?? "?") isLive=\(details?["isLive"] as? Bool ?? false)")

        let streamingData = json["streamingData"] as? [String: Any]
        if options.isBrief {
            print("   streamingData keys: \((streamingData?.keys.sorted() ?? []).joined(separator: ", "))")
            print("   hlsManifestUrl: \(streamingData?["hlsManifestUrl"] is String ? "present" : "missing")")
            return
        }
        let adaptive = streamingData?["adaptiveFormats"] as? [[String: Any]] ?? []
        let audio = adaptive.filter { ($0["mimeType"] as? String)?.hasPrefix("audio/") == true }
        print("   streamingData: \(adaptive.count) adaptive formats, \(audio.count) audio,"
            + " \(audio.count { $0["url"] != nil }) with a plain url, \(audio.count { $0["signatureCipher"] != nil }) ciphered")

        // What a player could open when there is no HLS manifest: the plain files.
        let muxed = streamingData?["formats"] as? [[String: Any]] ?? []
        print("   streamingData.formats (picture and sound in one file): \(muxed.count)")
        for format in muxed {
            print("     • itag=\(format["itag"] as? Int ?? 0) \(format["qualityLabel"] as? String ?? "?")"
                + " mime=\((format["mimeType"] as? String ?? "?").prefix(40)) url=\(format["url"] != nil ? "plain" : "missing")")
            // Whether the whole file serves, or only its start as with the separate files.
            if let urlString = format["url"] as? String, let url = URL(string: urlString),
               let length = (format["contentLength"] as? String).flatMap(Int.init), length > 4096
            {
                var results: [String] = []
                for offset in [0, length / 4, length / 2, length * 3 / 4, length - 1024] {
                    var ranged = URLRequest(url: url)
                    ranged.setValue("AppleCoreMedia/1.0.0.22D82 (iPhone; U; CPU OS 18_3_2 like Mac OS X; en_us)", forHTTPHeaderField: "User-Agent")
                    ranged.setValue("bytes=\(offset)-\(offset + 1023)", forHTTPHeaderField: "Range")
                    let status = await ((try? session.data(for: ranged))?.1 as? HTTPURLResponse)?.statusCode ?? 0
                    results.append("\(offset / 1000)k→\(status)")
                }
                print("       contentLength=\(length / 1000)k, a kilobyte at five depths: \(results.joined(separator: ", "))")
            }
        }
        let pictures = adaptive.filter { ($0["mimeType"] as? String)?.hasPrefix("video/") == true }
        let pictureKinds = Set(pictures.map { format in
            "\(format["qualityLabel"] as? String ?? "?") \((format["mimeType"] as? String ?? "?").split(separator: ";").first ?? "")"
                + " \((format["mimeType"] as? String ?? "").contains("avc1") ? "avc1" : "other")"
                + (format["url"] != nil ? "" : " (no plain url)")
        })
        print("   adaptive picture formats: \(pictureKinds.sorted().joined(separator: ", "))")
        let audioKinds = Set(audio.map { format in
            "\((format["mimeType"] as? String ?? "?").prefix(34)) \(format["audioQuality"] as? String ?? "?")"
                + " track=\(((format["audioTrack"] as? [String: Any])?["displayName"] as? String) ?? "-")"
        })
        let options = DownloadOption.options(inPlayer: json).map { option in
            "\(option.height)p " + (option.byteCount.map { "\(Double($0 / 10000) / 100) MB" } ?? "size not given")
        }
        print("   as a download (H.264 and AAC): \(options.isEmpty ? "nothing" : options.joined(separator: ", "))")
        print("   adaptive audio formats: \(audioKinds.sorted().prefix(12).joined(separator: " | "))")
        if let sample = adaptive.first {
            print("   keys of an adaptive format: \(sample.keys.sorted().joined(separator: ", "))")
        }

        // A song's sound-only file is small. Whether it serves from its first byte to its last
        // decides whether a song can play from it: a kilobyte at five depths, as AVPlayer asks.
        let soundFiles = audio
            .filter { ($0["mimeType"] as? String)?.contains("mp4a") == true && $0["url"] != nil }
            .sorted { ($0["bitrate"] as? Int ?? 0) > ($1["bitrate"] as? Int ?? 0) }
        for format in soundFiles.prefix(4) {
            guard let urlString = format["url"] as? String, let url = URL(string: urlString),
                  let length = (format["contentLength"] as? String).flatMap(Int.init), length > 4096
            else { continue }
            var results: [String] = []
            for offset in [0, length / 4, length / 2, length * 3 / 4, length - 1024] {
                var ranged = URLRequest(url: url)
                ranged.setValue("AppleCoreMedia/1.0.0.22D82 (iPhone; U; CPU OS 18_3_2 like Mac OS X; en_us)", forHTTPHeaderField: "User-Agent")
                ranged.setValue("bytes=\(offset)-\(offset + 1023)", forHTTPHeaderField: "Range")
                let status = await ((try? session.data(for: ranged))?.1 as? HTTPURLResponse)?.statusCode ?? 0
                results.append("\(offset / 1000)k→\(status)")
            }
            print("   sound-only file itag=\(format["itag"] as? Int ?? 0) \(format["audioQuality"] as? String ?? "?")"
                + " bitrate=\(format["bitrate"] as? Int ?? 0) contentLength=\(length / 1000)k"
                + " track=\(((format["audioTrack"] as? [String: Any])?["displayName"] as? String) ?? "-")"
                + " drc=\(format["isDrc"] as? Bool ?? false): \(results.joined(separator: ", "))")
        }
        print("   streamingData keys: \((streamingData?.keys.sorted() ?? []).joined(separator: ", "))")

        // Whether a plain file serves a byte range to a player that isn't YouTube's app, and what
        // its segment index (`sidx`, at `indexRange`) says: enough to write an HLS playlist for it.
        if let format = adaptive.first(where: { ($0["mimeType"] as? String)?.contains("avc1") == true && $0["url"] != nil }),
           let urlString = format["url"] as? String, let url = URL(string: urlString),
           let indexRange = format["indexRange"] as? [String: Any],
           let start = (indexRange["start"] as? String).flatMap(Int.init), let end = (indexRange["end"] as? String).flatMap(Int.init)
        {
            for agent in [userAgent, "AppleCoreMedia/1.0.0.22D82 (iPhone; U; CPU OS 18_3_2 like Mac OS X; en_us)"] {
                var ranged = URLRequest(url: url)
                ranged.setValue(agent, forHTTPHeaderField: "User-Agent")
                ranged.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                let (bytes, rangedResponse) = try await session.data(for: ranged)
                let http = rangedResponse as? HTTPURLResponse
                print("   ranged GET of the index as \(agent.prefix(22))…: HTTP \(http?.statusCode ?? 0), \(bytes.count) bytes,"
                    + " Content-Range \(http?.value(forHTTPHeaderField: "Content-Range") == nil ? "missing" : "present")")
                if bytes.count > 32, http?.statusCode == 206 {
                    let box = String(decoding: bytes[4 ..< 8], as: UTF8.self)
                    let version = bytes[8]
                    func u32(_ offset: Int) -> UInt32 {
                        bytes[offset ..< offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
                    }
                    let timescale = u32(16)
                    let countOffset = version == 0 ? 30 : 38
                    let count = bytes[countOffset ..< countOffset + 2].reduce(0) { $0 << 8 | Int($1) }
                    print("     index box: \(box) v\(version) timescale=\(timescale) references=\(count)"
                        + " init=\((format["initRange"] as? [String: Any])?["end"] as? String ?? "?") contentLength=\(format["contentLength"] as? String ?? "?")")
                }
            }
            // YouTube serves the start of a file to anyone and may refuse the rest to a player
            // without its attestation token: ask for a kilobyte at several depths.
            if let length = (format["contentLength"] as? String).flatMap(Int.init) {
                for agent in ["AppleCoreMedia/1.0.0.22D82 (iPhone; U; CPU OS 18_3_2 like Mac OS X; en_us)", userAgent] {
                    var results: [String] = []
                    for offset in [500_000, 2_000_000, 6_000_000, 12_000_000, length / 2, length - 2048] where offset > 0 && offset < length {
                        var deep = URLRequest(url: url)
                        deep.setValue(agent, forHTTPHeaderField: "User-Agent")
                        deep.setValue("bytes=\(offset)-\(offset + 1023)", forHTTPHeaderField: "Range")
                        let status = try await ((session.data(for: deep)).1 as? HTTPURLResponse)?.statusCode ?? 0
                        results.append("\(offset / 1000)k→\(status)")
                    }
                    print("   a kilobyte of the \(format["qualityLabel"] as? String ?? "?") file at several depths, as \(agent.prefix(18))…:"
                        + " \(results.joined(separator: ", "))")
                }
            }
        }

        guard let manifest = streamingData?["hlsManifestUrl"] as? String, let manifestURL = URL(string: manifest) else {
            print("   ❌ No streamingData.hlsManifestUrl")
            return
        }
        print("   hlsManifestUrl: present, host \(manifestURL.host ?? "?")")

        let (master, masterStatus) = try await fetch(manifestURL)
        let lines = String(decoding: master, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        let media = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }
        let variants = lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF:") }
        print("   master playlist: HTTP \(masterStatus), \(variants.count) variants, \(media.count) audio renditions")
        let renditions = media.map(hlsAttributes(in:))
        for attributes in renditions {
            let shown = ["GROUP-ID", "NAME", "LANGUAGE", "DEFAULT"]
                .compactMap { key in attributes[key].map { "\(key)=\($0)" } }
                .joined(separator: " ")
            print("     • \(shown)")
        }
        // Picture qualities, as the variants list them (the URLs are not printed).
        let qualities = Set(variants.map(hlsAttributes(in:)).compactMap { attributes -> String? in
            guard let resolution = attributes["RESOLUTION"] else { return nil }
            let codec = attributes["CODECS"]?.split(separator: ",").first.map { String($0.prefix(4)) } ?? "?"
            return "\(resolution)@\(attributes["FRAME-RATE"] ?? "?") \(codec)"
        })
        print("   picture: \(qualities.sorted().joined(separator: ", "))")
        let subtitles = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=SUBTITLES") }.map(hlsAttributes(in:))
        print("   subtitle renditions in the manifest: \(subtitles.count)")
        for attributes in subtitles.prefix(6) {
            let shown = ["GROUP-ID", "NAME", "LANGUAGE", "DEFAULT", "AUTOSELECT", "FORCED"]
                .compactMap { key in attributes[key].map { "\(key)=\($0)" } }
                .joined(separator: " ")
            print("     • \(shown)")
        }
        let otherMedia = Set(lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") }.compactMap { hlsAttributes(in: $0)["TYPE"] })
        print("   media types in the manifest: \(otherMedia.sorted().joined(separator: ", "))")

        // What else of the response a native player would use.
        let captions = ((json["captions"] as? [String: Any])?["playerCaptionsTracklistRenderer"] as? [String: Any])?["captionTracks"]
            as? [[String: Any]] ?? []
        print("   captions.captionTracks: \(captions.count)")
        for track in captions.prefix(6) {
            let name = ((track["name"] as? [String: Any])?["runs"] as? [[String: Any]])?.first?["text"] as? String
                ?? (track["name"] as? [String: Any])?["simpleText"] as? String ?? "?"
            print("     • \(track["languageCode"] as? String ?? "?") kind=\(track["kind"] as? String ?? "-") name=\(name)"
                + " baseUrl=\(track["baseUrl"] != nil ? "present" : "missing") translatable=\(track["isTranslatable"] as? Bool ?? false)")
        }
        let storyboard = ((json["storyboards"] as? [String: Any])?["playerStoryboardSpecRenderer"] as? [String: Any])?["spec"] as? String
        print("   storyboards.playerStoryboardSpecRenderer.spec: \(storyboard == nil ? "missing" : "present")")
        print("   playbackTracking keys: \(((json["playbackTracking"] as? [String: Any])?.keys.sorted() ?? []).joined(separator: ", "))")

        let fullRate = Set(variants.map(hlsAttributes(in:)).compactMap { attributes in
            attributes["CODECS"]?.contains("mp4a.40.2") == true ? attributes["AUDIO"] : nil
        })
        print("   audio groups with full-rate AAC (mp4a.40.2): \(fullRate.sorted().joined(separator: ", "))")

        // One sound-only playlist and its first segment, to see that the stream really serves.
        guard let playlistURL = renditions.first?["URI"].flatMap(URL.init(string:)) else { return }
        let (playlist, playlistStatus) = try await fetch(playlistURL)
        let segments = String(decoding: playlist, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("#") }
        print("   audio playlist: HTTP \(playlistStatus), \(segments.count) segments")
        if let segment = segments.first.flatMap({ URL(string: String($0)) }) {
            let (bytes, segmentStatus) = try await fetch(segment)
            print("   first segment: HTTP \(segmentStatus), \(bytes.count) bytes")
        }
    } catch {
        print("❌ Error: \(error.localizedDescription)")
    }
}

/// The `KEY=value` pairs of an HLS tag line; a quoted value may hold commas.
private func hlsAttributes(in line: String) -> [String: String] {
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
