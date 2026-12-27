import Foundation

// MARK: - MP4Error

/// Why a stream of MP4 data couldn't be read as what a download is made of.
package enum MP4Error: Error, Equatable {
    /// What arrived where a box should begin is not a box.
    case notABox
    /// A box the reader needs is missing or cut short.
    case malformed(String)
    /// The fragments name their data by its place in the original file, which a copy doesn't keep.
    case absoluteOffsets
    /// The stream is encrypted (a rented or bought film).
    case protected
}

// MARK: - MP4Box

/// One box of an ISO base media file, by where it lies in its bytes.
struct MP4Box {
    let type: String
    /// The box's content, after its header.
    let body: Range<Int>
}

// MARK: - MP4Reader

/// Reads the boxes of an MP4 file that is held in memory.
enum MP4Reader {
    /// The boxes lying one after another in `range`. Stops at the first that doesn't fit.
    static func boxes(in bytes: [UInt8], range: Range<Int>) -> [MP4Box] {
        var result: [MP4Box] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            var size = UInt64(Self.uint32(bytes, offset))
            var header = 8
            if size == 1 {
                guard offset + 16 <= range.upperBound else { break }
                size = Self.uint64(bytes, offset + 8)
                header = 16
            } else if size == 0 {
                size = UInt64(range.upperBound - offset)
            }
            guard size >= UInt64(header), size <= UInt64(range.upperBound - offset) else { break }
            let type = MP4Reader.name(bytes[offset + 4 ..< offset + 8])
            result.append(MP4Box(type: type, body: offset + header ..< offset + Int(size)))
            offset += Int(size)
        }
        return result
    }

    /// The first box of a type along a path of nested boxes, as in `["trak", "mdia", "mdhd"]`.
    static func box(at path: [String], in bytes: [UInt8], range: Range<Int>) -> MP4Box? {
        var range = range
        var found: MP4Box?
        for type in path {
            guard let box = Self.boxes(in: bytes, range: range).first(where: { $0.type == type }) else { return nil }
            found = box
            range = box.body
        }
        return found
    }

    /// The four characters that name a box or a kind of track.
    static func name(_ bytes: some Sequence<UInt8>) -> String {
        String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    static func uint32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return bytes[offset ..< offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func uint64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= bytes.count else { return 0 }
        return bytes[offset ..< offset + 8].reduce(0) { $0 << 8 | UInt64($1) }
    }
}

// MARK: - MP4StreamParser

/// Cuts a stream of MP4 data, which arrives in pieces of any size, into its top-level boxes.
///
/// A page's player hands the decoder a fragment as it comes off the network, so one box is
/// spread over several pieces and one piece may hold the end of a box and the start of the next.
package struct MP4StreamParser {
    package struct TopLevelBox: Equatable {
        package let type: String
        /// The whole box, header included.
        package let data: Data
    }

    /// No box of a video is anywhere near this size; a larger one means the stream is not MP4.
    private static let largestBox: UInt64 = 1 << 30

    private var pending = Data()

    package init() {}

    /// The bytes held back until the rest of their box arrives.
    package var pendingCount: Int {
        self.pending.count
    }

    package mutating func append(_ data: Data) throws -> [TopLevelBox] {
        self.pending.append(data)
        var boxes: [TopLevelBox] = []
        while self.pending.count >= 8 {
            let start = self.pending.startIndex
            var size = UInt64(Self.uint32(self.pending, start))
            var header: UInt64 = 8
            if size == 1 {
                guard self.pending.count >= 16 else { break }
                size = UInt64(Self.uint32(self.pending, start + 8)) << 32 | UInt64(Self.uint32(self.pending, start + 12))
                header = 16
            }
            let name = self.pending[start + 4 ..< start + 8]
            guard size >= header, size <= Self.largestBox, name.allSatisfy({ (0x20 ... 0x7E).contains($0) }) else {
                self.pending = Data()
                throw MP4Error.notABox
            }
            guard self.pending.count >= Int(size) else { break }
            boxes.append(TopLevelBox(
                type: MP4Reader.name(name),
                data: Data(self.pending.prefix(Int(size)))
            ))
            self.pending = Data(self.pending.dropFirst(Int(size)))
        }
        return boxes
    }

    /// Forgets a box that was cut off: what comes next starts a new one.
    package mutating func reset() {
        self.pending = Data()
    }

    private static func uint32(_ data: Data, _ index: Data.Index) -> UInt32 {
        data[index ..< index + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}

// MARK: - MP4InitInfo

/// What a stream's first boxes (`ftyp` and `moov`) say about the track that follows.
package struct MP4InitInfo: Equatable, Sendable {
    /// Units of time in a second, for the times of this track's fragments.
    package let timescale: UInt32
    /// How long a sample lasts when a fragment doesn't say.
    package let defaultSampleDuration: UInt32
    package let isVideo: Bool
    package let width: Int
    package let height: Int

    package static func read(moov data: Data) throws -> MP4InitInfo {
        let bytes = [UInt8](data)
        guard let moov = MP4Reader.boxes(in: bytes, range: 0 ..< bytes.count).first(where: { $0.type == "moov" }) else {
            throw MP4Error.malformed("moov")
        }
        let top = MP4Reader.boxes(in: bytes, range: moov.body)
        if top.contains(where: { $0.type == "pssh" }) {
            throw MP4Error.protected
        }
        guard let trak = top.first(where: { $0.type == "trak" }),
              let mdhd = MP4Reader.box(at: ["mdia", "mdhd"], in: bytes, range: trak.body),
              let hdlr = MP4Reader.box(at: ["mdia", "hdlr"], in: bytes, range: trak.body),
              mdhd.body.count >= 24, hdlr.body.count >= 12
        else {
            throw MP4Error.malformed("trak")
        }
        // Version 1 holds its two dates in 8 bytes each, version 0 in 4.
        let timescale = MP4Reader.uint32(bytes, mdhd.body.lowerBound + (bytes[mdhd.body.lowerBound] == 1 ? 20 : 12))
        guard timescale > 0 else {
            throw MP4Error.malformed("mdhd")
        }
        let handler = MP4Reader.name(bytes[hdlr.body.lowerBound + 8 ..< hdlr.body.lowerBound + 12])

        if let stsd = MP4Reader.box(at: ["mdia", "minf", "stbl", "stsd"], in: bytes, range: trak.body), stsd.body.count >= 16 {
            let entry = MP4Reader.name(bytes[stsd.body.lowerBound + 12 ..< stsd.body.lowerBound + 16])
            if entry == "encv" || entry == "enca" {
                throw MP4Error.protected
            }
        }

        var width = 0
        var height = 0
        if let tkhd = MP4Reader.box(at: ["tkhd"], in: bytes, range: trak.body), tkhd.body.count >= 84 {
            // The last two fields, as 16.16 fixed point.
            width = Int(MP4Reader.uint32(bytes, tkhd.body.upperBound - 8) >> 16)
            height = Int(MP4Reader.uint32(bytes, tkhd.body.upperBound - 4) >> 16)
        }

        var defaultDuration: UInt32 = 0
        if let trex = MP4Reader.box(at: ["mvex", "trex"], in: bytes, range: moov.body), trex.body.count >= 16 {
            defaultDuration = MP4Reader.uint32(bytes, trex.body.lowerBound + 12)
        }
        return MP4InitInfo(
            timescale: timescale,
            defaultSampleDuration: defaultDuration,
            isVideo: handler == "vide",
            width: width,
            height: height
        )
    }
}

// MARK: - MP4InitPatcher

/// Prepares a stream's first boxes for a file that holds the stream's fragments after them.
enum MP4InitPatcher {
    /// Sets the lengths the first boxes state to zero.
    ///
    /// YouTube writes the video's whole length into them. The system's reader takes that for
    /// media the boxes themselves describe and adds the fragments to it, so a file read twice
    /// as long as it is. Zero is how a fragmented file says "as long as my fragments".
    static func withoutDurations(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        guard let moov = MP4Reader.boxes(in: bytes, range: 0 ..< bytes.count).first(where: { $0.type == "moov" }) else {
            return data
        }
        func zero(_ range: Range<Int>) {
            guard range.lowerBound >= 0, range.upperBound <= bytes.count else { return }
            for index in range {
                bytes[index] = 0
            }
        }
        // A header box whose length follows its dates and one or two more fields.
        func zeroDuration(of box: MP4Box, fieldsBefore: Int) {
            guard !box.body.isEmpty else { return }
            let start = box.body.lowerBound
            // Version 1 holds the dates and the length in 8 bytes each, version 0 in 4.
            if bytes[start] == 1 {
                zero(start + 4 + 16 + fieldsBefore * 4 ..< start + 4 + 16 + fieldsBefore * 4 + 8)
            } else {
                zero(start + 4 + 8 + fieldsBefore * 4 ..< start + 4 + 8 + fieldsBefore * 4 + 4)
            }
        }
        for box in MP4Reader.boxes(in: bytes, range: moov.body) {
            switch box.type {
            case "mvhd":
                zeroDuration(of: box, fieldsBefore: 1)
            case "trak":
                if let tkhd = MP4Reader.box(at: ["tkhd"], in: bytes, range: box.body) {
                    zeroDuration(of: tkhd, fieldsBefore: 2)
                }
                if let mdhd = MP4Reader.box(at: ["mdia", "mdhd"], in: bytes, range: box.body) {
                    zeroDuration(of: mdhd, fieldsBefore: 1)
                }
                // An edit that shifts the track's start keeps its shift and loses its length.
                if let elst = MP4Reader.box(at: ["edts", "elst"], in: bytes, range: box.body), elst.body.count >= 8,
                   MP4Reader.uint32(bytes, elst.body.lowerBound + 4) == 1
                {
                    let start = elst.body.lowerBound + 8
                    zero(start ..< start + (bytes[elst.body.lowerBound] == 1 ? 8 : 4))
                }
            default:
                break
            }
        }
        return Data(bytes)
    }
}

// MARK: - MP4FragmentInfo

/// When a fragment (`moof` with its `mdat`) starts and how long it lasts, in its track's timescale.
package struct MP4FragmentInfo: Equatable, Sendable {
    package let start: UInt64
    package let duration: UInt64

    package static func read(moof data: Data, defaults: MP4InitInfo) throws -> MP4FragmentInfo {
        let bytes = [UInt8](data)
        guard let moof = MP4Reader.boxes(in: bytes, range: 0 ..< bytes.count).first(where: { $0.type == "moof" }),
              let traf = MP4Reader.boxes(in: bytes, range: moof.body).first(where: { $0.type == "traf" })
        else {
            throw MP4Error.malformed("moof")
        }
        let boxes = MP4Reader.boxes(in: bytes, range: traf.body)
        guard let tfhd = boxes.first(where: { $0.type == "tfhd" }), tfhd.body.count >= 8,
              let tfdt = boxes.first(where: { $0.type == "tfdt" }), tfdt.body.count >= 8
        else {
            throw MP4Error.malformed("traf")
        }

        let tfhdFlags = MP4Reader.uint32(bytes, tfhd.body.lowerBound) & 0xFFFFFF
        // A copy of the fragment lies elsewhere in its file than the original did.
        if tfhdFlags & 0x000001 != 0 {
            throw MP4Error.absoluteOffsets
        }
        var sampleDuration = defaults.defaultSampleDuration
        if tfhdFlags & 0x000008 != 0 {
            // After the track ID comes the sample description index, when it is there.
            let offset = tfhd.body.lowerBound + 8 + (tfhdFlags & 0x000002 != 0 ? 4 : 0)
            guard offset + 4 <= tfhd.body.upperBound else {
                throw MP4Error.malformed("tfhd")
            }
            sampleDuration = MP4Reader.uint32(bytes, offset)
        }

        let start: UInt64
        if bytes[tfdt.body.lowerBound] == 1 {
            guard tfdt.body.count >= 12 else {
                throw MP4Error.malformed("tfdt")
            }
            start = MP4Reader.uint64(bytes, tfdt.body.lowerBound + 4)
        } else {
            start = UInt64(MP4Reader.uint32(bytes, tfdt.body.lowerBound + 4))
        }

        var duration: UInt64 = 0
        for trun in boxes where trun.type == "trun" {
            guard trun.body.count >= 8 else {
                throw MP4Error.malformed("trun")
            }
            let flags = MP4Reader.uint32(bytes, trun.body.lowerBound) & 0xFFFFFF
            let count = Int(MP4Reader.uint32(bytes, trun.body.lowerBound + 4))
            guard flags & 0x000100 != 0 else {
                duration += UInt64(count) * UInt64(sampleDuration)
                continue
            }
            // Each sample's fields, of which the duration is the first.
            let fields = [0x000100, 0x000200, 0x000400, 0x000800].count(where: { flags & UInt32($0) != 0 })
            var offset = trun.body.lowerBound + 8 + (flags & 0x000001 != 0 ? 4 : 0) + (flags & 0x000004 != 0 ? 4 : 0)
            guard offset + count * fields * 4 <= trun.body.upperBound else {
                throw MP4Error.malformed("trun")
            }
            for _ in 0 ..< count {
                duration += UInt64(MP4Reader.uint32(bytes, offset))
                offset += fields * 4
            }
        }
        return MP4FragmentInfo(start: start, duration: duration)
    }
}
