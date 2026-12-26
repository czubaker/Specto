import Foundation
import Testing
@testable import SpectoDownloadCore

@Suite("The qualities a video can be downloaded in")
struct DownloadOptionTests {
    private func picture(_ label: String, _ codec: String = "avc1.4D401F", height: Int = 0, length: String?) -> [String: Any] {
        var format: [String: Any] = ["mimeType": "video/mp4; codecs=\"\(codec)\"", "qualityLabel": label, "height": height]
        format["contentLength"] = length
        return format
    }

    private func sound(_ length: String?) -> [String: Any] {
        var format: [String: Any] = ["mimeType": "audio/mp4; codecs=\"mp4a.40.2\""]
        format["contentLength"] = length
        return format
    }

    private func player(_ formats: [[String: Any]]) -> [String: Any] {
        ["streamingData": ["adaptiveFormats": formats]]
    }

    @Test("A quality's size is its picture and the better sound")
    func aQualitysSizeIsItsPictureAndTheBetterSound() {
        let options = DownloadOption.options(inPlayer: self.player([
            self.picture("360p", length: "7990000"),
            self.picture("720p60", length: "23800000"),
            // What a download is not made of: another codec, and a picture above 1080p.
            self.picture("720p60", "av01.0.08M.08", length: "9000000"),
            self.picture("1440p", length: "300000000"),
            self.sound("6840000"),
            self.sound("18140000"),
        ]))
        #expect(options == [
            DownloadOption(height: 720, byteCount: 41_940_000),
            DownloadOption(height: 360, byteCount: 26_130_000),
        ])
    }

    @Test("Two files of one quality are one choice, the larger")
    func twoFilesOfOneQualityAreOneChoice() {
        let formats = [self.picture("240p", length: "320000"), self.picture("240p", length: "433081"), self.sound("309000")]
        for formats in [formats, formats.reversed()] {
            #expect(DownloadOption.options(inPlayer: self.player(formats)) == [DownloadOption(height: 240, byteCount: 742_081)])
        }
    }

    @Test("A tall video goes by YouTube's name for the quality")
    func aTallVideoGoesByYouTubesNameForTheQuality() {
        let options = DownloadOption.options(inPlayer: self.player([
            self.picture("1080p", height: 1920, length: "1000"), self.sound("1000"),
        ]))
        #expect(options.map(\.height) == [1080])
    }

    @Test("A finished file goes by YouTube's name for its quality", arguments: [
        (1920, 1080, 1080), (1080, 1920, 1080), (1920, 804, 1080), (1440, 1080, 1080),
        (720, 1280, 720), (854, 480, 480), (426, 240, 240), (256, 144, 144),
    ])
    func aFinishedFileGoesByYouTubesNameForItsQuality(width: Int, height: Int, quality: Int) {
        #expect(DownloadOption.quality(width: width, height: height) == quality)
    }

    @Test("A size that isn't known is not made up")
    func aSizeThatIsntKnownIsNotMadeUp() {
        #expect(DownloadOption.options(inPlayer: self.player([self.picture("480p", length: nil), self.sound("1000")]))
            == [DownloadOption(height: 480, byteCount: nil)])
        #expect(DownloadOption.options(inPlayer: self.player([self.picture("480p", length: "1000")]))
            == [DownloadOption(height: 480, byteCount: nil)])
        #expect(DownloadOption.options(inPlayer: ["playabilityStatus": ["status": "LOGIN_REQUIRED"]]).isEmpty)
    }
}
