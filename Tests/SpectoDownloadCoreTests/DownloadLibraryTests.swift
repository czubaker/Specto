import Foundation
import Testing
@testable import SpectoDownloadCore

@Suite("The list of downloaded videos")
struct DownloadLibraryTests {
    private func root() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("specto-library-\(UUID().uuidString)")
    }

    @Test("The list outlives the app")
    func theListOutlivesTheApp() {
        let root = self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        var library = DownloadLibrary(root: root)
        let first = library.add(DownloadedVideo(videoId: "aaaaaaaaaaa", title: "First", channelName: "Channel"))
        let second = library.add(DownloadedVideo(videoId: "bbbbbbbbbbb", title: "Second"))
        // Listed once.
        let again = library.add(DownloadedVideo(videoId: "aaaaaaaaaaa", title: "Again"))
        #expect(first && second && !again)
        library.update("aaaaaaaaaaa") { $0.status = .failed
            $0.failure = .refused
            $0.failureReason = "Private video"
        }

        let reopened = DownloadLibrary(root: root)
        #expect(reopened.videos.map(\.videoId) == ["bbbbbbbbbbb", "aaaaaaaaaaa"])
        #expect(reopened.video("aaaaaaaaaaa")?.failureReason == "Private video")
        #expect(reopened.video("aaaaaaaaaaa")?.channelName == "Channel")
    }

    @Test("A download the app's end cut off waits for its turn again")
    func aDownloadTheAppsEndCutOffWaitsForItsTurnAgain() throws {
        let root = self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        var library = DownloadLibrary(root: root)
        library.add(DownloadedVideo(videoId: "aaaaaaaaaaa", title: "Cut off"))
        library.update("aaaaaaaaaaa") { $0.status = .downloading }
        let tracks = library.tracksFolder(for: "aaaaaaaaaaa")
        try FileManager.default.createDirectory(at: tracks, withIntermediateDirectories: true)
        try Data([1]).write(to: tracks.appendingPathComponent("video-0.mp4"))

        let reopened = DownloadLibrary(root: root)
        #expect(reopened.video("aaaaaaaaaaa")?.status == .waiting)
        #expect(!FileManager.default.fileExists(atPath: tracks.path))
    }

    @Test("A finished video whose file is gone is forgotten")
    func aFinishedVideoWhoseFileIsGoneIsForgotten() throws {
        let root = self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        var library = DownloadLibrary(root: root)
        for id in ["aaaaaaaaaaa", "bbbbbbbbbbb"] {
            library.add(DownloadedVideo(videoId: id, title: id))
            library.update(id) { $0.status = .finished
                $0.byteCount = 100
            }
        }
        try Data([1]).write(to: library.fileURL(for: "aaaaaaaaaaa"))

        let reopened = DownloadLibrary(root: root)
        #expect(reopened.videos.map(\.videoId) == ["aaaaaaaaaaa"])
        #expect(reopened.totalByteCount == 100)
    }

    @Test("An entry this build can't read doesn't empty the list")
    func anEntryThisBuildCantReadDoesntEmptyTheList() throws {
        let root = self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        var library = DownloadLibrary(root: root)
        let added = library.add(DownloadedVideo(videoId: "aaaaaaaaaaa", title: "Kept"))
        #expect(added)
        library.update("aaaaaaaaaaa") { $0.status = .failed
            $0.failure = .storage
        }
        // What a later build of the app might write: a reason and a state this one has no name for.
        let index = root.appendingPathComponent("index.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: index))
        var stored = try #require(object as? [[String: Any]])
        stored[0]["failure"] = "somethingNew"
        var other = stored[0]
        other["videoId"] = "bbbbbbbbbbb"
        other["status"] = "somethingNew"
        stored.append(other)
        try JSONSerialization.data(withJSONObject: stored).write(to: index)

        let reopened = DownloadLibrary(root: root)
        #expect(reopened.videos.map(\.videoId) == ["aaaaaaaaaaa"])
        #expect(reopened.video("aaaaaaaaaaa")?.failure == .interrupted)
    }

    @Test("A full device is told from other failures")
    func aFullDeviceIsToldFromOtherFailures() {
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let wrapped = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)),
        ])
        #expect(StorageShortage.isCause(of: full))
        #expect(StorageShortage.isCause(of: wrapped))
        #expect(StorageShortage.isCause(of: CapturedVideoMuxer.MuxError.outOfSpace))
        #expect(!StorageShortage.isCause(of: CapturedVideoMuxer.MuxError.unreadable))
        #expect(!StorageShortage.isCause(of: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
    }

    @Test("A video goes on from where it was left, but not from its first or last seconds")
    func aVideoGoesOnFromWhereItWasLeft() {
        #expect(DownloadResume.place(at: 754, of: 1120) == 754)
        #expect(DownloadResume.place(at: 4, of: 1120) == nil)
        #expect(DownloadResume.place(at: 1115, of: 1120) == nil)
        // A length that isn't known yet keeps the place.
        #expect(DownloadResume.place(at: 754, of: 0) == 754)
        #expect(DownloadResume.place(at: .nan, of: 1120) == nil)
    }

    @Test("Removing a video removes its files")
    func removingAVideoRemovesItsFiles() throws {
        let root = self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        var library = DownloadLibrary(root: root)
        library.add(DownloadedVideo(videoId: "aaaaaaaaaaa", title: "Gone"))
        try Data([1]).write(to: library.fileURL(for: "aaaaaaaaaaa"))
        library.remove("aaaaaaaaaaa")
        #expect(library.videos.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: library.folder(for: "aaaaaaaaaaa").path))
    }

    @Test("Only a video ID becomes a folder's name")
    func onlyAVideoIDBecomesAFoldersName() {
        let root = self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        var library = DownloadLibrary(root: root)
        let outside = library.add(DownloadedVideo(videoId: "../outside", title: "No"))
        let empty = library.add(DownloadedVideo(videoId: "", title: "No"))
        #expect(!outside && !empty)
        #expect(library.videos.isEmpty)
        #expect(DownloadLibrary.isVideoID("dQw4w9WgXcQ"))
        #expect(DownloadLibrary.isVideoID("a-b_c123456"))
        #expect(!DownloadLibrary.isVideoID("a/b"))
        #expect(!DownloadLibrary.isVideoID("a.b"))
    }
}
