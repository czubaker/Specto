import Foundation

// MARK: - CapturedTrack

/// One track of a captured video, in a file of its own: its first boxes and then its fragments
/// in the order of their times.
package struct CapturedTrack: Equatable, Sendable {
    package let url: URL
    /// How far the track reaches without a break, in seconds.
    package let duration: Double
    package let width: Int
    package let height: Int
    package let byteCount: Int64
}

// MARK: - CapturedMedia

/// The picture and the sound of a captured video.
package struct CapturedMedia: Equatable, Sendable {
    package let video: CapturedTrack
    package let audio: CapturedTrack
}

// MARK: - MediaCaptureError

package enum MediaCaptureError: Error, Equatable {
    /// The page's player was given a format a file can't be made of (`mimeType`).
    case unsupportedFormat(String)
    /// The picture or the sound never arrived whole.
    case incomplete
}

// MARK: - MediaCaptureAssembler

/// Turns what a page's player appends to its source buffers into one file per track.
///
/// The player appends a stream of MP4 data to each buffer: the track's first boxes, then
/// fragments. It may append the same fragment twice, start again in another quality (new first
/// boxes), or append an advertisement's stream in between. Each stream with its own first boxes
/// is kept apart here as a rendition, and a download is made of the rendition of each kind that
/// reaches furthest without a break.
package actor MediaCaptureAssembler {
    package enum Kind: Sendable {
        case video
        case audio
    }

    /// How much has arrived.
    package struct Coverage: Equatable, Sendable {
        /// Seconds of picture from the start without a break.
        package var video: Double = 0
        /// Seconds of sound from the start without a break.
        package var audio: Double = 0
        /// Everything written, of every rendition.
        package var byteCount: Int64 = 0
        /// The picture's height in the rendition that reaches furthest.
        package var height = 0

        /// What both tracks have.
        package var seconds: Double {
            min(self.video, self.audio)
        }
    }

    private struct Fragment {
        let start: UInt64
        let duration: UInt64
        let offset: UInt64
        let length: UInt64
    }

    private final class Rendition {
        let kind: Kind
        /// The stream's first boxes as the player appended them, which is what tells one
        /// rendition from another.
        let initData: Data
        /// The same boxes as the file starts with (`MP4InitPatcher`).
        let fileStart: Data
        let info: MP4InitInfo
        let url: URL
        let handle: FileHandle
        var fragments: [Fragment] = []
        var starts = Set<UInt64>()
        var size: UInt64
        /// Whether every fragment arrived after the one before it in time.
        var isOrdered = true

        init(kind: Kind, initData: Data, info: MP4InitInfo, url: URL) throws {
            self.kind = kind
            self.initData = initData
            self.info = info
            self.url = url
            FileManager.default.createFile(atPath: url.path, contents: nil)
            self.handle = try FileHandle(forWritingTo: url)
            self.fileStart = MP4InitPatcher.withoutDurations(initData)
            try self.handle.write(contentsOf: self.fileStart)
            self.size = UInt64(self.fileStart.count)
        }

        /// The fragments from the track's start for as long as each follows the one before, and
        /// the time the last of them ends.
        func contiguous() -> (fragments: [Fragment], end: UInt64) {
            let sorted = self.isOrdered ? self.fragments : self.fragments.sorted { $0.start < $1.start }
            // A sample or two of slack: the times of neighbours rarely meet exactly.
            let slack = UInt64(self.info.timescale / 10)
            guard let first = sorted.first, first.start <= UInt64(self.info.timescale / 2) else { return ([], 0) }
            var end = first.start
            var count = 0
            for fragment in sorted {
                guard fragment.start <= end + slack else { break }
                end = max(end, fragment.start + fragment.duration)
                count += 1
            }
            return (Array(sorted.prefix(count)), end)
        }

        var seconds: Double {
            Double(self.contiguous().end) / Double(self.info.timescale)
        }
    }

    private struct Buffer {
        let kind: Kind
        var parser = MP4StreamParser()
        var pendingStart: Data?
        var pendingFragmentHeader: Data?
        var rendition: Rendition?
    }

    private let directory: URL
    private var buffers: [Int: Buffer] = [:]
    private var renditions: [Rendition] = []

    /// The first thing that went wrong; nothing is taken in after it.
    package private(set) var failure: Error?

    /// - Parameter directory: where the tracks' files are written. It is made if missing.
    package init(directory: URL) {
        self.directory = directory
    }

    /// The page's player made a source buffer for `mimeType`.
    package func addBuffer(id: Int, mimeType: String) {
        let type = mimeType.lowercased()
        guard type.contains("mp4") else {
            self.fail(MediaCaptureError.unsupportedFormat(mimeType))
            return
        }
        self.buffers[id] = Buffer(kind: type.hasPrefix("audio/") ? .audio : .video)
    }

    /// The page's player appended `data` to a buffer.
    package func append(id: Int, data: Data) {
        // Taken out while it changes: with a second reference left in the dictionary, every piece
        // would copy all that has arrived of the box it belongs to.
        guard self.failure == nil, var buffer = self.buffers.removeValue(forKey: id) else { return }
        do {
            for box in try buffer.parser.append(data) {
                try self.take(box, into: &buffer)
            }
        } catch {
            self.fail(error)
        }
        self.buffers[id] = buffer
    }

    /// The page's player dropped what it was appending: the next data starts a new box.
    package func abort(id: Int) {
        self.buffers[id]?.parser.reset()
        self.buffers[id]?.pendingFragmentHeader = nil
    }

    package func coverage() -> Coverage {
        var coverage = Coverage()
        coverage.byteCount = Int64(self.renditions.reduce(0) { $0 + $1.size })
        if let video = self.best(.video) {
            coverage.video = video.seconds
            coverage.height = video.info.height
        }
        coverage.audio = self.best(.audio)?.seconds ?? 0
        return coverage
    }

    /// Whether there is a picture and a sound that both reach the end of a video that long.
    package func reaches(duration: Double, tolerance: Double = 2) -> Bool {
        self.fitting(.video, duration: duration, tolerance: tolerance) != nil
            && self.fitting(.audio, duration: duration, tolerance: tolerance) != nil
    }

    /// Closes the files and hands over the picture and the sound of the video.
    ///
    /// - Parameter duration: how long the video is; a track that ends more than `tolerance`
    ///   seconds short of it is not whole, and one that goes on longer is not this video's.
    package func finish(duration: Double, tolerance: Double = 2) throws -> CapturedMedia {
        if let failure {
            throw failure
        }
        guard let video = self.fitting(.video, duration: duration, tolerance: tolerance),
              let audio = self.fitting(.audio, duration: duration, tolerance: tolerance)
        else {
            throw MediaCaptureError.incomplete
        }
        let tracks = try [video, audio].map { try self.close($0) }
        for rendition in self.renditions where rendition !== video && rendition !== audio {
            try? rendition.handle.close()
            try? FileManager.default.removeItem(at: rendition.url)
        }
        self.renditions = []
        self.buffers = [:]
        return CapturedMedia(video: tracks[0], audio: tracks[1])
    }

    /// Closes and removes everything written.
    package func discard() {
        for rendition in self.renditions {
            try? rendition.handle.close()
            try? FileManager.default.removeItem(at: rendition.url)
        }
        self.renditions = []
        self.buffers = [:]
    }

    // MARK: Taking boxes

    private func take(_ box: MP4StreamParser.TopLevelBox, into buffer: inout Buffer) throws {
        switch box.type {
        case "ftyp":
            buffer.pendingStart = box.data
            buffer.pendingFragmentHeader = nil
        case "moov":
            let initData = (buffer.pendingStart ?? Data()) + box.data
            buffer.pendingStart = nil
            buffer.pendingFragmentHeader = nil
            buffer.rendition = try self.rendition(kind: buffer.kind, initData: initData, moov: box.data)
        case "moof":
            buffer.pendingFragmentHeader = box.data
        case "mdat":
            guard let header = buffer.pendingFragmentHeader, let rendition = buffer.rendition else { return }
            buffer.pendingFragmentHeader = nil
            try self.add(header: header, body: box.data, to: rendition)
        default:
            // An index (`sidx`) counts bytes of the original file, and the rest is not needed.
            break
        }
    }

    /// The rendition these first boxes belong to: the player sends them again after a seek.
    private func rendition(kind: Kind, initData: Data, moov: Data) throws -> Rendition {
        if let known = self.renditions.first(where: { $0.kind == kind && $0.initData == initData }) {
            return known
        }
        let info = try MP4InitInfo.read(moov: moov)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        let name = "\(kind == .video ? "video" : "audio")-\(self.renditions.count).\(kind == .video ? "mp4" : "m4a")"
        let rendition = try Rendition(kind: kind, initData: initData, info: info, url: self.directory.appendingPathComponent(name))
        self.renditions.append(rendition)
        return rendition
    }

    private func add(header: Data, body: Data, to rendition: Rendition) throws {
        let info = try MP4FragmentInfo.read(moof: header, defaults: rendition.info)
        // The player fetches a fragment again when it comes back to it.
        guard rendition.starts.insert(info.start).inserted else { return }
        if let last = rendition.fragments.last, info.start < last.start {
            rendition.isOrdered = false
        }
        try rendition.handle.write(contentsOf: header)
        try rendition.handle.write(contentsOf: body)
        let length = UInt64(header.count + body.count)
        rendition.fragments.append(Fragment(start: info.start, duration: info.duration, offset: rendition.size, length: length))
        rendition.size += length
    }

    private func best(_ kind: Kind) -> Rendition? {
        self.renditions.filter { $0.kind == kind }.max { $0.seconds < $1.seconds }
    }

    /// The track of a video that long: one that ends where the video does, give or take
    /// `tolerance` seconds, and of those the one that ends nearest. The longest is not always
    /// the video's: an advertisement before a short video can be longer than the video.
    private func fitting(_ kind: Kind, duration: Double, tolerance: Double) -> Rendition? {
        self.renditions
            .filter { $0.kind == kind && abs($0.seconds - duration) <= tolerance }
            .min { abs($0.seconds - duration) < abs($1.seconds - duration) }
    }

    /// Closes a rendition's file, and writes it anew when its fragments are out of order or go
    /// on past a break.
    private func close(_ rendition: Rendition) throws -> CapturedTrack {
        try rendition.handle.close()
        let (fragments, end) = rendition.contiguous()
        var size = rendition.size
        if !rendition.isOrdered || fragments.count != rendition.fragments.count {
            let ordered = rendition.url.deletingLastPathComponent()
                .appendingPathComponent("ordered-" + rendition.url.lastPathComponent)
            FileManager.default.createFile(atPath: ordered.path, contents: nil)
            let reader = try FileHandle(forReadingFrom: rendition.url)
            let writer = try FileHandle(forWritingTo: ordered)
            defer {
                try? reader.close()
                try? writer.close()
            }
            try writer.write(contentsOf: rendition.fileStart)
            size = UInt64(rendition.fileStart.count)
            for fragment in fragments {
                try reader.seek(toOffset: fragment.offset)
                guard let data = try reader.read(upToCount: Int(fragment.length)), data.count == Int(fragment.length) else {
                    throw MediaCaptureError.incomplete
                }
                try writer.write(contentsOf: data)
                size += fragment.length
            }
            _ = try FileManager.default.replaceItemAt(rendition.url, withItemAt: ordered)
        }
        return CapturedTrack(
            url: rendition.url,
            duration: Double(end) / Double(rendition.info.timescale),
            width: rendition.info.width,
            height: rendition.info.height,
            byteCount: Int64(size)
        )
    }

    private func fail(_ error: Error) {
        if self.failure == nil {
            self.failure = error
        }
    }
}
