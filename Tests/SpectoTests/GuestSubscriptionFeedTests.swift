import Foundation
import Testing
@testable import Specto

/// The Guest's subscriptions feed (ADR-0071): merged newest first, kept per
/// channel for half an hour, fetched four at a time, failures kept apart.
@Suite(.serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct GuestSubscriptionFeedTests {
    /// Channels' feeds, with a clock, failures, and a gate that holds fetches.
    @MainActor
    final class FakeChannels {
        var uploads: [String: [YouTubeChannelUpload]] = [:]
        var failing: Set<String> = []
        var holds = false
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        private(set) var fetches: [String] = []
        private(set) var active = 0
        private(set) var maxActive = 0
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func fetch(_ channelId: String) async throws -> [YouTubeChannelUpload] {
            self.fetches.append(channelId)
            self.active += 1
            self.maxActive = max(self.maxActive, self.active)
            defer { self.active -= 1 }
            if self.holds {
                await withCheckedContinuation { self.waiters.append($0) }
            } else {
                await Task.yield()
            }
            if self.failing.contains(channelId) {
                throw URLError(.notConnectedToInternet)
            }
            return self.uploads[channelId] ?? []
        }

        func releaseAll() {
            self.holds = false
            let waiters = self.waiters
            self.waiters = []
            waiters.forEach { $0.resume() }
        }

        var waitingCount: Int {
            self.waiters.count
        }

        func feed() -> GuestSubscriptionFeed {
            GuestSubscriptionFeed(
                fetch: { [unowned self] channelId in try await self.fetch(channelId) },
                now: { [unowned self] in self.now }
            )
        }
    }

    static func upload(_ id: String, channel: String, at seconds: TimeInterval) -> YouTubeChannelUpload {
        YouTubeChannelUpload(
            video: YouTubeVideo(videoId: id, title: "Video \(id)", channelName: channel, channelId: channel),
            publishedAt: Date(timeIntervalSince1970: seconds)
        )
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 1000 where !condition() {
            await Task.yield()
        }
    }

    @Test("Merges channels newest first, each video once, up to the cap")
    func mergesNewestFirst() async throws {
        let fake = FakeChannels()
        fake.uploads = [
            "a": [Self.upload("a2", channel: "a", at: 300), Self.upload("a1", channel: "a", at: 100)],
            "b": [Self.upload("b1", channel: "b", at: 200), Self.upload("a2", channel: "b", at: 300)],
        ]
        let feed = fake.feed()

        let uploads = try await feed.uploads(channelIDs: ["a", "b", "a"])

        #expect(uploads.map(\.video.videoId) == ["a2", "b1", "a1"])
        #expect(fake.fetches.sorted() == ["a", "b"])

        let many = (0 ..< 200).map { Self.upload("v\($0)", channel: "c", at: TimeInterval($0)) }
        #expect(GuestSubscriptionFeed.merge([many]).count == GuestSubscriptionFeed.maxUploads)
        #expect(GuestSubscriptionFeed.merge([many]).first?.video.videoId == "v199")
    }

    @Test("Keeps each channel for half an hour unless forced")
    func cachesPerChannel() async throws {
        let fake = FakeChannels()
        fake.uploads = ["a": [Self.upload("a1", channel: "a", at: 1)]]
        let feed = fake.feed()

        _ = try await feed.uploads(channelIDs: ["a"])
        fake.now += GuestSubscriptionFeed.refreshInterval - 1
        _ = try await feed.uploads(channelIDs: ["a"])
        #expect(fake.fetches == ["a"])

        fake.now += 2
        _ = try await feed.uploads(channelIDs: ["a"])
        #expect(fake.fetches == ["a", "a"])

        _ = try await feed.uploads(channelIDs: ["a"], forceRefresh: true)
        #expect(fake.fetches == ["a", "a", "a"])
    }

    @Test("A channel that fails keeps its last uploads and is tried again later")
    func failureKeepsLastUploads() async throws {
        let fake = FakeChannels()
        fake.uploads = [
            "a": [Self.upload("a1", channel: "a", at: 1)],
            "b": [Self.upload("b1", channel: "b", at: 2)],
        ]
        let feed = fake.feed()
        _ = try await feed.uploads(channelIDs: ["a", "b"])

        fake.failing = ["a"]
        fake.now += GuestSubscriptionFeed.refreshInterval + 1
        let afterFailure = try await feed.uploads(channelIDs: ["a", "b"])
        #expect(afterFailure.map(\.video.videoId) == ["b1", "a1"])
        #expect(fake.fetches.count == 4)

        fake.now += GuestSubscriptionFeed.retryInterval - 1
        _ = try await feed.uploads(channelIDs: ["a", "b"])
        #expect(fake.fetches.count == 4)

        fake.failing = []
        fake.now += 2
        _ = try await feed.uploads(channelIDs: ["a", "b"])
        #expect(fake.fetches.suffix(1) == ["a"])
    }

    @Test("Throws only when no channel has loaded")
    func throwsWhenNothingLoaded() async throws {
        let fake = FakeChannels()
        fake.uploads = ["b": [Self.upload("b1", channel: "b", at: 2)]]
        fake.failing = ["a", "b"]
        let feed = fake.feed()

        await #expect(throws: URLError.self) {
            try await feed.uploads(channelIDs: ["a", "b"])
        }
        // Still within the retry wait: the error stands instead of an empty feed.
        await #expect(throws: URLError.self) {
            try await feed.uploads(channelIDs: ["a", "b"])
        }

        fake.failing = ["a"]
        fake.now += GuestSubscriptionFeed.retryInterval + 1
        let uploads = try await feed.uploads(channelIDs: ["a", "b"])
        #expect(uploads.map(\.video.videoId) == ["b1"])
        #expect(try await feed.uploads(channelIDs: []).isEmpty)
    }

    @Test("Callers at the same time share each channel's fetch")
    func coalescesConcurrentCallers() async throws {
        let fake = FakeChannels()
        fake.uploads = ["a": [Self.upload("a1", channel: "a", at: 1)], "b": []]
        fake.holds = true
        let feed = fake.feed()

        let first = Task { try await feed.uploads(channelIDs: ["a", "b"]) }
        let second = Task { try await feed.uploads(channelIDs: ["a", "b"]) }
        await self.waitUntil { fake.waitingCount == 2 }
        fake.releaseAll()

        #expect(try await first.value.map(\.video.videoId) == ["a1"])
        #expect(try await second.value.map(\.video.videoId) == ["a1"])
        #expect(fake.fetches.sorted() == ["a", "b"])
    }

    @Test("Never fetches more than four channels at once")
    func limitsConcurrency() async throws {
        let fake = FakeChannels()
        let ids = (0 ..< 10).map { "c\($0)" }
        for id in ids {
            fake.uploads[id] = [Self.upload("\(id)-v", channel: id, at: 1)]
        }
        fake.holds = true
        let feed = fake.feed()

        let load = Task { try await feed.uploads(channelIDs: ids) }
        await self.waitUntil { fake.waitingCount == GuestSubscriptionFeed.maxConcurrentFetches }
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(fake.fetches.count == GuestSubscriptionFeed.maxConcurrentFetches)

        // The rest start only as slots free up.
        fake.releaseAll()
        #expect(try await load.value.count == ids.count)
        #expect(fake.fetches.count == ids.count)
        #expect(fake.maxActive == GuestSubscriptionFeed.maxConcurrentFetches)
    }

    @Test("Channels the Guest left drop out and load again when it returns")
    func unsubscribedChannelsDropOut() async throws {
        let fake = FakeChannels()
        fake.uploads = [
            "a": [Self.upload("a1", channel: "a", at: 1)],
            "b": [Self.upload("b1", channel: "b", at: 2)],
        ]
        let feed = fake.feed()
        _ = try await feed.uploads(channelIDs: ["a", "b"])

        #expect(try await feed.uploads(channelIDs: ["a"]).map(\.video.videoId) == ["a1"])
        #expect(feed.cachedUploads(channelIDs: ["a", "b"]).map(\.video.videoId) == ["a1"])

        _ = try await feed.uploads(channelIDs: ["a", "b"])
        #expect(fake.fetches.filter { $0 == "b" }.count == 2)
        #expect(fake.fetches.filter { $0 == "a" }.count == 1)
    }
}
