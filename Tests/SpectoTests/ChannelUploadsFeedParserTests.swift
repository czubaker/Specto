import Foundation
import Testing
@testable import Specto

/// A channel's public uploads feed (`/feeds/videos.xml`), the shape verified
/// with `api-explorer channel-feed` (ADR-0071). Placeholder IDs only.
@Suite(.tags(.parser))
struct ChannelUploadsFeedParserTests {
    static let channelID = "UC" + String(repeating: "a", count: 22)

    static func entry(
        videoId: String?,
        title: String = "A video",
        link: String? = nil,
        published: String = "2026-12-04T19:05:13+00:00"
    ) -> String {
        let id = videoId ?? "missing"
        return """
         <entry>
          <id>yt:video:\(id)</id>
          \(videoId.map { "<yt:videoId>\($0)</yt:videoId>" } ?? "")
          <yt:channelId>\(Self.channelID)</yt:channelId>
          <title>\(title)</title>
          <link rel="alternate" href="\(link ?? "https://www.youtube.com/watch?v=\(id)")"/>
          <author>
           <name>Test Channel</name>
           <uri>https://www.youtube.com/channel/\(Self.channelID)</uri>
          </author>
          <published>\(published)</published>
          <updated>2026-12-05T01:00:00+00:00</updated>
          <media:group>
           <media:title>Media title, not the entry's</media:title>
           <media:thumbnail url="https://i2.ytimg.com/vi/\(id)/hqdefault.jpg" width="480" height="360"/>
           <media:description>Description</media:description>
           <media:community><media:statistics views="15669"/></media:community>
          </media:group>
         </entry>
        """
    }

    static func feed(_ entries: [String]) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
         <link rel="self" href="http://www.youtube.com/feeds/videos.xml?channel_id=\(self.channelID)"/>
         <id>yt:channel:\(self.channelID.dropFirst(2))</id>
         <yt:channelId>\(self.channelID.dropFirst(2))</yt:channelId>
         <title>Feed title</title>
         <author>
          <name>Channel author</name>
          <uri>https://www.youtube.com/channel/\(self.channelID)</uri>
         </author>
        \(entries.joined(separator: "\n"))
        </feed>
        """.utf8)
    }

    @Test("Reads each upload's video, channel, Short marker and exact time")
    func readsUploads() throws {
        let data = Self.feed([
            Self.entry(videoId: "vid000long1", title: "A long video &amp; more"),
            Self.entry(
                videoId: "vid000shrt2",
                title: "A Short",
                link: "https://www.youtube.com/shorts/vid000shrt2",
                published: "2026-12-03T20:00:35+00:00"
            ),
        ])

        let uploads = try #require(ChannelUploadsFeedParser.uploads(from: data))

        #expect(uploads.map(\.video.videoId) == ["vid000long1", "vid000shrt2"])
        let long = uploads[0].video
        #expect(long.title == "A long video & more")
        #expect(long.channelName == "Test Channel")
        #expect(long.channelId == Self.channelID)
        #expect(!long.isShort)
        #expect(long.thumbnailURL == GuestVideo.thumbnailURL(videoId: "vid000long1"))
        #expect(long.lengthText == nil)
        #expect(long.viewCountText == nil)
        #expect(uploads[1].video.isShort)
        #expect(uploads[0].publishedAt == Date(timeIntervalSince1970: 1_796_411_113))
        #expect(uploads[1].publishedAt == Date(timeIntervalSince1970: 1_796_328_035))
    }

    @Test("Leaves out entries without a video ID or a readable time")
    func skipsIncompleteEntries() throws {
        let data = Self.feed([
            Self.entry(videoId: nil),
            Self.entry(videoId: "vid000late3", published: "yesterday"),
            Self.entry(videoId: "not-an-id"),
            Self.entry(videoId: "vid000good4", published: "2026-12-04T19:05:13.250Z"),
        ])

        let uploads = try #require(ChannelUploadsFeedParser.uploads(from: data))

        #expect(uploads.map(\.video.videoId) == ["vid000good4"])
        #expect(uploads[0].publishedAt == Date(timeIntervalSince1970: 1_796_411_113.25))
    }

    @Test("A feed without uploads is empty, and anything else isn't a feed")
    func emptyAndInvalidFeeds() {
        #expect(ChannelUploadsFeedParser.uploads(from: Self.feed([])) == [])
        #expect(ChannelUploadsFeedParser.uploads(from: Data("<html><body>Not found</body></html>".utf8)) == nil)
        #expect(ChannelUploadsFeedParser.uploads(from: Data("{}".utf8)) == nil)
        #expect(ChannelUploadsFeedParser.uploads(from: Data()) == nil)
    }

    @Test("Checks channel and video IDs")
    func identifiers() {
        #expect(ChannelUploadsFeedParser.isChannelID(Self.channelID))
        #expect(!ChannelUploadsFeedParser.isChannelID("UCshort"))
        #expect(!ChannelUploadsFeedParser.isChannelID("XX" + String(repeating: "a", count: 22)))
        #expect(!ChannelUploadsFeedParser.isChannelID("UC" + String(repeating: "a", count: 21) + "&"))
        #expect(ChannelUploadsFeedParser.isVideoID("vid000long1"))
        #expect(ChannelUploadsFeedParser.isVideoID("a-b_c-d_e-f"))
        #expect(!ChannelUploadsFeedParser.isVideoID("vid000long"))
        #expect(!ChannelUploadsFeedParser.isVideoID("vid000/ong1"))
    }
}
