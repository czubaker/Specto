import Foundation
import Testing
@testable import SpectoDownloadCore

@Suite("Reading the MP4 data a page appends")
struct MP4BoxesTests {
    @Test("Boxes that arrive in pieces come out whole")
    func boxesThatArriveInPiecesComeOutWhole() throws {
        let stream = MP4Fixture.stream(moov: MP4Fixture.moov(), count: 3)
        for size in [1, 7, 8, 13, 100, stream.count] {
            var parser = MP4StreamParser()
            var boxes: [MP4StreamParser.TopLevelBox] = []
            var offset = 0
            while offset < stream.count {
                let end = min(offset + size, stream.count)
                boxes += try parser.append(stream.subdata(in: offset ..< end))
                offset = end
            }
            #expect(boxes.map(\.type) == ["ftyp", "moov", "moof", "mdat", "moof", "mdat", "moof", "mdat"])
            #expect(boxes.reduce(Data()) { $0 + $1.data } == stream)
            #expect(parser.pendingCount == 0)
        }
    }

    @Test("Data that is not a box is refused")
    func dataThatIsNotABoxIsRefused() {
        var parser = MP4StreamParser()
        #expect(throws: MP4Error.notABox) {
            try parser.append(Data([0, 0, 0, 2, 1, 2, 3, 4, 9, 9]))
        }
    }

    @Test("A reset forgets the box that was cut off")
    func aResetForgetsTheBoxThatWasCutOff() throws {
        var parser = MP4StreamParser()
        let fragment = MP4Fixture.fragment(start: 0)
        #expect(try parser.append(fragment.moof.prefix(20)).isEmpty)
        parser.reset()
        #expect(try parser.append(fragment.moof).map(\.type) == ["moof"])
    }

    @Test("The first boxes say what the track is")
    func theFirstBoxesSayWhatTheTrackIs() throws {
        let info = try MP4InitInfo.read(moov: MP4Fixture.moov(timescale: 15360, width: 1920, height: 1080, defaultSampleDuration: 512))
        #expect(info == MP4InitInfo(timescale: 15360, defaultSampleDuration: 512, isVideo: true, width: 1920, height: 1080))
        #expect(try !MP4InitInfo.read(moov: MP4Fixture.moov(isVideo: false)).isVideo)
    }

    @Test("An encrypted stream is refused")
    func anEncryptedStreamIsRefused() {
        let moov = MP4Fixture.moov(extra: MP4Fixture.box("pssh", MP4Fixture.u32(0)))
        #expect(throws: MP4Error.protected) {
            try MP4InitInfo.read(moov: moov)
        }
    }

    @Test("A fragment's time and length are read")
    func aFragmentsTimeAndLengthAreRead() throws {
        let defaults = try MP4InitInfo.read(moov: MP4Fixture.moov(defaultSampleDuration: 40))
        let stated = MP4Fixture.fragment(start: 5000, samples: 12, sampleDuration: 100)
        #expect(try MP4FragmentInfo.read(moof: stated.moof, defaults: defaults) == MP4FragmentInfo(start: 5000, duration: 1200))
        // Without a duration per sample, the track's default counts.
        let unstated = MP4Fixture.fragment(start: 7, samples: 5, statesDurations: false)
        #expect(try MP4FragmentInfo.read(moof: unstated.moof, defaults: defaults) == MP4FragmentInfo(start: 7, duration: 200))
    }

    @Test("A fragment tied to its place in the original file is refused")
    func aFragmentTiedToItsPlaceInTheOriginalFileIsRefused() throws {
        let defaults = try MP4InitInfo.read(moov: MP4Fixture.moov())
        let fragment = MP4Fixture.fragment(start: 0, tfhdFlags: 0x000001)
        #expect(throws: MP4Error.absoluteOffsets) {
            try MP4FragmentInfo.read(moof: fragment.moof, defaults: defaults)
        }
    }

    @Test("The stated lengths are set to zero and nothing else changes")
    func theStatedLengthsAreSetToZeroAndNothingElseChanges() throws {
        let moov = MP4Fixture.moov(timescale: 600, duration: 123_456, marker: 0x5A)
        let patched = MP4InitPatcher.withoutDurations(MP4Fixture.ftyp() + moov)
        #expect(patched.count == MP4Fixture.ftyp().count + moov.count)
        let expected = MP4Fixture.ftyp() + MP4Fixture.moov(timescale: 600, duration: 0, marker: 0x5A)
        // The edit keeps where the track starts (1024) and loses only its length.
        #expect(patched == expected)
        #expect(try MP4InitInfo.read(moov: patched.dropFirst(MP4Fixture.ftyp().count)).timescale == 600)
    }
}
