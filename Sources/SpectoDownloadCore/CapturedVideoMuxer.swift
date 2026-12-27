import AVFoundation
import Foundation

// MARK: - CapturedVideoMuxer

/// Makes one MP4 file of a captured video's picture and sound, which arrive as a file each.
///
/// Nothing is encoded again: the samples are copied as they are into an ordinary MP4 file, which
/// the system's player opens from disk and seeks in at once.
package enum CapturedVideoMuxer {
    package struct Output: Equatable, Sendable {
        package let duration: Double
        package let width: Int
        package let height: Int
        package let byteCount: Int64
    }

    package enum MuxError: Error, Equatable {
        /// A captured file has no track the system can read.
        case unreadable
        /// The system refused to write the file.
        case exportFailed(String)
        /// The device has no room for the file.
        case outOfSpace
    }

    /// - Parameter destination: where the file is written; a file already there is replaced.
    package static func mux(_ media: CapturedMedia, to destination: URL) async throws -> Output {
        let videoAsset = AVURLAsset(url: media.video.url)
        let audioAsset = AVURLAsset(url: media.audio.url)
        guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
              let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first
        else {
            throw MuxError.unreadable
        }

        let composition = AVMutableComposition()
        guard let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let sound = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            throw MuxError.unreadable
        }
        try await picture.insertTimeRange(videoTrack.load(.timeRange), of: videoTrack, at: .zero)
        try await sound.insertTimeRange(audioTrack.load(.timeRange), of: audioTrack, at: .zero)
        picture.preferredTransform = try await videoTrack.load(.preferredTransform)

        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw MuxError.exportFailed("no export session")
        }
        try? FileManager.default.removeItem(at: destination)
        do {
            try await export.export(to: destination, as: .mp4)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            // A download that was removed meanwhile: not a file that could not be made.
            try Task.checkCancellation()
            if StorageShortage.isCause(of: error) {
                throw MuxError.outOfSpace
            }
            throw MuxError.exportFailed(error.localizedDescription)
        }
        return try await Self.inspect(destination)
    }

    /// Reads a finished file back: that it opens, how long it is and how large its picture.
    package static func inspect(_ url: URL) async throws -> Output {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              try await !asset.loadTracks(withMediaType: .audio).isEmpty,
              duration.isFinite, duration > 0
        else {
            throw MuxError.unreadable
        }
        let size = try await video.load(.naturalSize)
        let bytes = try (url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return Output(duration: duration, width: Int(size.width), height: Int(size.height), byteCount: bytes)
    }
}

// MARK: - StorageShortage

/// Tells a failure that means the device has no room left from every other one.
package enum StorageShortage {
    package static func isCause(of error: any Error) -> Bool {
        if let mux = error as? CapturedVideoMuxer.MuxError, mux == .outOfSpace {
            return true
        }
        var next: NSError? = error as NSError
        // The system wraps the cause: a few levels down at most.
        for _ in 0 ..< 5 {
            guard let current = next else { break }
            switch (current.domain, current.code) {
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
                 (NSPOSIXErrorDomain, Int(ENOSPC)),
                 (NSPOSIXErrorDomain, Int(EDQUOT)),
                 (AVFoundationErrorDomain, AVError.Code.diskFull.rawValue):
                return true
            default:
                next = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return false
    }
}
