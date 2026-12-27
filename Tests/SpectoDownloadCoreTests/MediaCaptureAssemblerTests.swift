import Foundation
import Testing
@testable import SpectoDownloadCore

@Suite("Making a track's file of what a page appends")
struct MediaCaptureAssemblerTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("specto-assembler-\(UUID().uuidString)")
    }

    private let video = MP4Fixture.moov(isVideo: true)
    private let audio = MP4Fixture.moov(isVideo: false, width: 0, height: 0)

    /// Feeds a stream in pieces of an awkward size, as the player's appends are.
    private func feed(_ data: Data, to assembler: MediaCaptureAssembler, buffer: Int) async {
        var offset = 0
        while offset < data.count {
            let end = min(offset + 37, data.count)
            await assembler.append(id: buffer, data: data.subdata(in: offset ..< end))
            offset = end
        }
    }

    @Test("Picture and sound become a file each")
    func pictureAndSoundBecomeAFileEach() async throws {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4; codecs=\"avc1.4D4020\"")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"")
        await self.feed(MP4Fixture.stream(moov: self.video, count: 5), to: assembler, buffer: 1)
        await self.feed(MP4Fixture.stream(moov: self.audio, count: 5), to: assembler, buffer: 2)

        let coverage = await assembler.coverage()
        #expect(coverage.video == 5)
        #expect(coverage.audio == 5)
        #expect(coverage.height == 720)

        let media = try await assembler.finish(duration: 5)
        #expect(media.video.duration == 5)
        #expect(media.video.height == 720)
        // The file is the stream with its stated lengths set to zero.
        let expected = MP4InitPatcher.withoutDurations(MP4Fixture.stream(moov: self.video, count: 5))
        #expect(try Data(contentsOf: media.video.url) == expected)
        #expect(media.video.byteCount == Int64(expected.count))
        #expect(media.audio.url.pathExtension == "m4a")
    }

    @Test("Boxes spread over many pieces of picture and sound in turn come out whole")
    func boxesSpreadOverManyPiecesComeOutWhole() async throws {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4")
        var picture = MP4Fixture.ftyp() + self.video
        var sound = MP4Fixture.ftyp() + self.audio
        for second in 0 ..< 3 {
            let header = MP4Fixture.fragment(start: UInt64(second) * 1000).moof
            // Bytes that differ along the box, so one lost, doubled or out of place shows.
            picture += header + Data(MP4Fixture.box("mdat", (0 ..< 20000).map { UInt8(truncatingIfNeeded: $0 / 7 + second) }))
            sound += header + Data(MP4Fixture.box("mdat", (0 ..< 3000).map { UInt8(truncatingIfNeeded: $0 / 5 + second) }))
        }

        var offset = 0
        while offset < max(picture.count, sound.count) {
            await assembler.append(id: 1, data: Data(picture.dropFirst(offset).prefix(101)))
            await assembler.append(id: 2, data: Data(sound.dropFirst(offset).prefix(101)))
            offset += 101
        }

        let media = try await assembler.finish(duration: 3)
        #expect(try Data(contentsOf: media.video.url) == MP4InitPatcher.withoutDurations(picture))
        #expect(try Data(contentsOf: media.audio.url) == MP4InitPatcher.withoutDurations(sound))
    }

    @Test("What is not MP4 fails the download, and nothing is taken in after it")
    func whatIsNotMP4FailsTheDownload() async {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.append(id: 1, data: Data(repeating: 0, count: 16))
        await assembler.append(id: 1, data: MP4Fixture.stream(moov: self.video, count: 1))

        #expect(await assembler.failure as? MP4Error == .notABox)
        #expect(await assembler.coverage().byteCount == 0)
    }

    @Test("A fragment that comes twice is kept once")
    func aFragmentThatComesTwiceIsKeptOnce() async throws {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4")
        let stream = MP4Fixture.stream(moov: self.video, count: 3)
        await assembler.append(id: 1, data: stream)
        // After a seek the player sends the first boxes and a fragment it already sent.
        let again = MP4Fixture.fragment(start: 1000)
        await assembler.append(id: 1, data: MP4Fixture.ftyp() + self.video + again.moof + again.mdat)
        await assembler.append(id: 2, data: MP4Fixture.stream(moov: self.audio, count: 3))

        let media = try await assembler.finish(duration: 3)
        #expect(try Data(contentsOf: media.video.url) == MP4InitPatcher.withoutDurations(stream))
    }

    @Test("Fragments that arrive out of order are written in order")
    func fragmentsThatArriveOutOfOrderAreWrittenInOrder() async throws {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4")
        var shuffled = MP4Fixture.ftyp() + self.video
        for second in [0, 2, 1, 3] {
            let fragment = MP4Fixture.fragment(start: UInt64(second) * 1000, payload: UInt8(second))
            shuffled += fragment.moof + fragment.mdat
        }
        var ordered = MP4Fixture.ftyp() + self.video
        for second in 0 ..< 4 {
            let fragment = MP4Fixture.fragment(start: UInt64(second) * 1000, payload: UInt8(second))
            ordered += fragment.moof + fragment.mdat
        }
        await assembler.append(id: 1, data: shuffled)
        await assembler.append(id: 2, data: MP4Fixture.stream(moov: self.audio, count: 4))

        let media = try await assembler.finish(duration: 4)
        #expect(try Data(contentsOf: media.video.url) == MP4InitPatcher.withoutDurations(ordered))
    }

    @Test("A track with a hole is not a whole video")
    func aTrackWithAHoleIsNotAWholeVideo() async {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4")
        var holed = MP4Fixture.ftyp() + self.video
        for second in [0, 1, 3, 4] {
            let fragment = MP4Fixture.fragment(start: UInt64(second) * 1000)
            holed += fragment.moof + fragment.mdat
        }
        await assembler.append(id: 1, data: holed)
        await assembler.append(id: 2, data: MP4Fixture.stream(moov: self.audio, count: 5))

        #expect(await assembler.coverage().video == 2)
        await #expect(throws: MediaCaptureError.incomplete) {
            try await assembler.finish(duration: 5)
        }
    }

    @Test("Another stream in the same buffer is kept apart")
    func anotherStreamInTheSameBufferIsKeptApart() async throws {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4")
        // An advertisement, or the first seconds in another quality: other first boxes.
        let other = MP4Fixture.moov(width: 640, height: 360)
        await assembler.append(id: 1, data: MP4Fixture.stream(moov: other, count: 2))
        let wanted = MP4Fixture.stream(moov: self.video, count: 6)
        await assembler.append(id: 1, data: wanted)
        await assembler.append(id: 2, data: MP4Fixture.stream(moov: self.audio, count: 6))

        let media = try await assembler.finish(duration: 6)
        #expect(media.video.height == 720)
        #expect(try Data(contentsOf: media.video.url) == MP4InitPatcher.withoutDurations(wanted))
        // Only the two tracks are left in the folder.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test("An advertisement longer than the video is not taken for it")
    func anAdvertisementLongerThanTheVideoIsNotTakenForIt() async throws {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4")
        // The advertisement comes first, in the same buffers, and is the longer of the two.
        let advertisement = MP4Fixture.moov(width: 640, height: 360)
        let advertisementSound = MP4Fixture.moov(isVideo: false, width: 0, height: 0, marker: 1)
        await assembler.append(id: 1, data: MP4Fixture.stream(moov: advertisement, count: 9))
        await assembler.append(id: 2, data: MP4Fixture.stream(moov: advertisementSound, count: 9))

        // With the advertisement alone there is nothing of a video four seconds long.
        #expect(await assembler.reaches(duration: 4) == false)

        let wanted = MP4Fixture.stream(moov: self.video, count: 4)
        let wantedSound = MP4Fixture.stream(moov: self.audio, count: 4)
        await assembler.append(id: 1, data: wanted)
        await assembler.append(id: 2, data: wantedSound)

        #expect(await assembler.reaches(duration: 4))
        let media = try await assembler.finish(duration: 4)
        #expect(media.video.height == 720)
        #expect(try Data(contentsOf: media.video.url) == MP4InitPatcher.withoutDurations(wanted))
        #expect(try Data(contentsOf: media.audio.url) == MP4InitPatcher.withoutDurations(wantedSound))
    }

    @Test("An aborted append does not shift what follows")
    func anAbortedAppendDoesNotShiftWhatFollows() async throws {
        let folder = self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let assembler = MediaCaptureAssembler(directory: folder)
        await assembler.addBuffer(id: 1, mimeType: "video/mp4")
        await assembler.addBuffer(id: 2, mimeType: "audio/mp4")
        let stream = MP4Fixture.stream(moov: self.video, count: 2)
        await assembler.append(id: 1, data: stream)
        let cut = MP4Fixture.fragment(start: 2000)
        await assembler.append(id: 1, data: cut.moof.prefix(30))
        await assembler.abort(id: 1)
        await assembler.append(id: 1, data: cut.moof + cut.mdat)
        await assembler.append(id: 2, data: MP4Fixture.stream(moov: self.audio, count: 3))

        #expect(await assembler.failure == nil)
        let media = try await assembler.finish(duration: 3)
        #expect(media.video.duration == 3)
    }

    @Test("A format a file can't be made of fails the download")
    func aFormatAFileCantBeMadeOfFailsTheDownload() async {
        let assembler = MediaCaptureAssembler(directory: self.folder())
        await assembler.addBuffer(id: 1, mimeType: "video/webm; codecs=\"vp9\"")
        #expect(await assembler.failure as? MediaCaptureError == .unsupportedFormat("video/webm; codecs=\"vp9\""))
    }
}
