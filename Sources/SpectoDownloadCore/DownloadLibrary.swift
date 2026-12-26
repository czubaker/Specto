import Foundation

// MARK: - DownloadedVideo

/// A video the viewer asked to keep on the device, and how far that has come.
package struct DownloadedVideo: Codable, Equatable, Identifiable, Sendable {
    package enum Status: String, Codable, Sendable {
        /// Asked for, and waiting for its turn.
        case waiting
        case downloading
        /// The file is on the device.
        case finished
        case failed
    }

    /// Why a download failed, for the screen to put into words.
    package enum Failure: String, Codable, Sendable {
        /// YouTube won't play the video (`failureReason` is YouTube's sentence, when it gave one).
        case refused
        case live
        /// A rented or bought film.
        case protected
        /// The connection or the page: trying again may work.
        case interrupted
        /// The device has no room for the file.
        case storage

        /// A reason that another build of the app wrote is one this build has no words for.
        package init(from decoder: any Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            self = Failure(rawValue: name) ?? .interrupted
        }
    }

    package let videoId: String
    package var title: String
    package var channelName: String?
    package var channelId: String?
    /// Length as the video's card shows it, e.g. "28:01".
    package var lengthText: String?
    package var duration: Double
    /// The quality the viewer chose (`DownloadOption`), which a second try asks for again.
    package var requestedHeight: Int?
    /// The quality it was downloaded in, by YouTube's name for it (`DownloadOption.quality`); 0 until then.
    package var height: Int
    package var byteCount: Int64
    package var addedAt: Date
    package var status: Status
    package var failure: Failure?
    package var failureReason: String?

    package var id: String {
        self.videoId
    }

    package init(
        videoId: String,
        title: String,
        channelName: String? = nil,
        channelId: String? = nil,
        lengthText: String? = nil,
        requestedHeight: Int? = nil,
        addedAt: Date = Date()
    ) {
        self.videoId = videoId
        self.title = title
        self.channelName = channelName
        self.channelId = channelId
        self.lengthText = lengthText
        self.requestedHeight = requestedHeight
        self.duration = 0
        self.height = 0
        self.byteCount = 0
        self.addedAt = addedAt
        self.status = .waiting
    }
}

// MARK: - DownloadLibrary

/// The downloaded videos and where their files are: a folder per video under `root`, and a list
/// of them all in `index.json`.
///
/// Not safe to use from several threads at once; its owner keeps it on one actor.
package struct DownloadLibrary {
    /// An entry of the stored list, or nothing where this build can't read it: the rest of a
    /// list that another build of the app wrote is kept.
    private struct StoredEntry: Decodable {
        let video: DownloadedVideo?

        init(from decoder: any Decoder) throws {
            self.video = try? DownloadedVideo(from: decoder)
        }
    }

    package let root: URL
    /// The newest first.
    package private(set) var videos: [DownloadedVideo] = []

    private var indexURL: URL {
        self.root.appendingPathComponent("index.json")
    }

    /// Reads the list. A download that was cut off by the app ending waits for its turn again,
    /// without what it had written, and a finished one whose file is gone is forgotten.
    package init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Downloads can be had again; they don't belong in a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = root
        try? folder.setResourceValues(values)

        if let data = try? Data(contentsOf: self.indexURL),
           let stored = try? JSONDecoder().decode([StoredEntry].self, from: data)
        {
            self.videos = stored.compactMap(\.video).compactMap { video in
                guard Self.isVideoID(video.videoId) else { return nil }
                var video = video
                switch video.status {
                case .finished:
                    return FileManager.default.fileExists(atPath: self.fileURL(for: video.videoId).path) ? video : nil
                case .downloading:
                    video.status = .waiting
                    try? FileManager.default.removeItem(at: self.tracksFolder(for: video.videoId))
                    return video
                case .waiting, .failed:
                    return video
                }
            }
        }
    }

    /// A video ID is eleven letters, digits, hyphens and underscores. Nothing else is made a
    /// folder's name.
    package static func isVideoID(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 64 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    package func folder(for videoId: String) -> URL {
        self.root.appendingPathComponent(videoId, isDirectory: true)
    }

    /// The finished video.
    package func fileURL(for videoId: String) -> URL {
        self.folder(for: videoId).appendingPathComponent("video.mp4")
    }

    /// The video's picture, for lists that are shown without a connection.
    package func thumbnailURL(for videoId: String) -> URL {
        self.folder(for: videoId).appendingPathComponent("thumbnail.jpg")
    }

    /// Where a download in progress keeps its tracks.
    package func tracksFolder(for videoId: String) -> URL {
        self.folder(for: videoId).appendingPathComponent("tracks", isDirectory: true)
    }

    package func video(_ videoId: String) -> DownloadedVideo? {
        self.videos.first { $0.videoId == videoId }
    }

    /// The bytes of every finished video.
    package var totalByteCount: Int64 {
        self.videos.filter { $0.status == .finished }.reduce(0) { $0 + $1.byteCount }
    }

    /// Lists a video, in front of the others. A video already listed is left as it is.
    @discardableResult
    package mutating func add(_ video: DownloadedVideo) -> Bool {
        guard Self.isVideoID(video.videoId), self.video(video.videoId) == nil else { return false }
        try? FileManager.default.createDirectory(at: self.folder(for: video.videoId), withIntermediateDirectories: true)
        self.videos.insert(video, at: 0)
        self.save()
        return true
    }

    package mutating func update(_ videoId: String, _ change: (inout DownloadedVideo) -> Void) {
        guard let index = self.videos.firstIndex(where: { $0.videoId == videoId }) else { return }
        change(&self.videos[index])
        self.save()
    }

    /// Forgets a video and removes its files.
    package mutating func remove(_ videoId: String) {
        guard Self.isVideoID(videoId) else { return }
        self.videos.removeAll { $0.videoId == videoId }
        try? FileManager.default.removeItem(at: self.folder(for: videoId))
        self.save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(self.videos) else { return }
        try? data.write(to: self.indexURL, options: .atomic)
    }
}

// MARK: - DownloadResume

/// Where a downloaded video goes on when it is opened again.
package enum DownloadResume {
    /// The place worth going back to: past the first seconds, and short of the end.
    package static func place(at seconds: Double, of duration: Double) -> Double? {
        guard seconds.isFinite, seconds >= 10 else { return nil }
        if duration > 0, seconds > duration - 10 {
            return nil
        }
        return seconds
    }
}
