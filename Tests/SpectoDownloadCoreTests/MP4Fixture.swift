import Foundation

/// Builds the boxes of a small fragmented MP4 stream, as a page's player appends them.
enum MP4Fixture {
    static func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    static func u32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    static func u64(_ value: UInt64) -> [UInt8] {
        self.u32(UInt32(value >> 32)) + self.u32(UInt32(value & 0xFFFF_FFFF))
    }

    static func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        self.u32(UInt32(body.count + 8)) + Array(type.utf8) + body
    }

    static func ftyp() -> Data {
        Data(self.box("ftyp", Array("dash".utf8) + self.u32(0) + Array("iso6avc1mp41".utf8)))
    }

    /// A `moov` that states `duration` everywhere YouTube states the video's length.
    static func moov(
        timescale: UInt32 = 1000,
        duration: UInt32 = 20000,
        isVideo: Bool = true,
        width: UInt32 = 1280,
        height: UInt32 = 720,
        defaultSampleDuration: UInt32 = 0,
        marker: UInt8 = 0,
        extra: [UInt8] = []
    ) -> Data {
        let mvhd = self.box("mvhd", self.u32(0) + self.u32(0) + self.u32(0) + self.u32(timescale) + self.u32(duration)
            + [UInt8](repeating: marker, count: 80))
        let tkhd = self.box("tkhd", self.u32(3) + self.u32(0) + self.u32(0) + self.u32(1) + self.u32(0) + self.u32(duration)
            + [UInt8](repeating: 0, count: 52) + self.u32(width << 16) + self.u32(height << 16))
        let elst = self.box("elst", self.u32(0) + self.u32(1) + self.u32(duration) + self.u32(1024) + self.u32(0x10000))
        let mdhd = self.box("mdhd", self.u32(0) + self.u32(0) + self.u32(0) + self.u32(timescale) + self.u32(duration) + self.u32(0))
        let hdlr = self.box("hdlr", self.u32(0) + self.u32(0) + Array((isVideo ? "vide" : "soun").utf8) + [UInt8](repeating: 0, count: 13))
        let trak = self.box("trak", tkhd + self.box("edts", elst) + self.box("mdia", mdhd + hdlr))
        let trex = self.box("trex", self.u32(0) + self.u32(1) + self.u32(1) + self.u32(defaultSampleDuration) + self.u32(0) + self.u32(0))
        return Data(self.box("moov", mvhd + trak + self.box("mvex", trex) + extra))
    }

    /// A fragment that starts at `start` and holds `samples` samples of `sampleDuration` each.
    static func fragment(
        start: UInt64,
        samples: UInt32 = 10,
        sampleDuration: UInt32 = 100,
        statesDurations: Bool = true,
        tfhdFlags: UInt32 = 0x020000,
        payload: UInt8 = 0xAB
    ) -> (moof: Data, mdat: Data) {
        let tfhd = self.box("tfhd", self.u32(tfhdFlags) + self.u32(1) + (tfhdFlags & 1 != 0 ? self.u64(0) : []))
        let tfdt = self.box("tfdt", self.u32(0x0100_0000) + self.u64(start))
        let trun = statesDurations
            ? self.box("trun", self.u32(0x000100) + self.u32(samples) + (0 ..< samples).flatMap { _ in self.u32(sampleDuration) })
            : self.box("trun", self.u32(0) + self.u32(samples))
        let moof = self.box("moof", self.box("mfhd", self.u32(0) + self.u32(1)) + self.box("traf", tfhd + tfdt + trun))
        let mdat = self.box("mdat", [UInt8](repeating: payload, count: 64))
        return (Data(moof), Data(mdat))
    }

    /// A whole track: its first boxes and `count` fragments of a second each, one after another.
    static func stream(moov: Data, count: Int) -> Data {
        var data = self.ftyp() + moov
        for index in 0 ..< count {
            let fragment = self.fragment(start: UInt64(index) * 1000)
            data += fragment.moof + fragment.mdat
        }
        return data
    }
}
