import Foundation

// MARK: - GuestSubscriptionFeed

/// The Guest's "new from subscriptions" feed (ADR-0071): the latest uploads
/// of every channel it subscribes to, from each channel's public feed, newest
/// first.
///
/// Each channel's uploads are kept for `refreshInterval`; a call fetches only
/// the channels whose time is up, at most `maxConcurrentFetches` at once, and
/// a channel already being fetched is shared rather than asked for twice. A
/// channel whose feed fails keeps the uploads it had and is tried again after
/// `retryInterval`.
@MainActor
final class GuestSubscriptionFeed {
    typealias Fetch = @MainActor (String) async throws -> [YouTubeChannelUpload]

    static let refreshInterval: TimeInterval = 30 * 60
    static let retryInterval: TimeInterval = 5 * 60
    static let maxConcurrentFetches = 4
    static let maxUploads = 150

    private struct ChannelState {
        var uploads: [YouTubeChannelUpload] = []
        /// Whether a fetch of this channel ever succeeded.
        var hasLoaded = false
        var validUntil: Date
        var lastError: (any Error)?
    }

    private let fetch: Fetch
    private let now: () -> Date
    private var channels: [String: ChannelState] = [:]
    private var inFlight: [String: Task<Void, Never>] = [:]
    private var activeFetches = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(fetch: @escaping Fetch, now: @escaping () -> Date = Date.init) {
        self.fetch = fetch
        self.now = now
    }

    /// The uploads of `channelIDs`, newest first, at most `maxUploads`.
    ///
    /// Throws only when no channel has ever loaded and at least one failed,
    /// so a page shows an error instead of an empty feed. `forceRefresh`
    /// fetches every channel again.
    func uploads(channelIDs: [String], forceRefresh: Bool = false) async throws -> [YouTubeChannelUpload] {
        var seen = Set<String>()
        let ids = channelIDs.filter { seen.insert($0).inserted }
        // Channels the Guest no longer subscribes to drop out.
        self.channels = self.channels.filter { seen.contains($0.key) }
        guard !ids.isEmpty else { return [] }

        let now = self.now()
        let stale = ids.filter { id in
            guard !forceRefresh, let state = self.channels[id] else { return true }
            return state.validUntil <= now
        }
        let tasks = stale.map(self.fetchTask(for:))
        for task in tasks {
            await task.value
        }
        try Task.checkCancellation()

        let states = ids.compactMap { self.channels[$0] }
        if !states.contains(where: \.hasLoaded), let error = states.lazy.compactMap(\.lastError).first {
            throw error
        }
        return Self.merge(states.map(\.uploads))
    }

    /// The uploads kept now, without fetching anything.
    func cachedUploads(channelIDs: [String]) -> [YouTubeChannelUpload] {
        Self.merge(channelIDs.compactMap { self.channels[$0]?.uploads })
    }

    /// Newest first, each video once, at most `maxUploads`.
    static func merge(_ lists: [[YouTubeChannelUpload]]) -> [YouTubeChannelUpload] {
        var seen = Set<String>()
        let unique = lists.joined().filter { seen.insert($0.video.videoId).inserted }
        return Array(unique.sorted { $0.publishedAt > $1.publishedAt }.prefix(Self.maxUploads))
    }

    // MARK: Fetching

    private func fetchTask(for channelId: String) -> Task<Void, Never> {
        if let task = self.inFlight[channelId] {
            return task
        }
        let task = Task {
            await self.acquireSlot()
            defer {
                self.releaseSlot()
                self.inFlight[channelId] = nil
            }
            do {
                let uploads = try await self.fetch(channelId)
                self.record(.success(uploads), for: channelId)
            } catch {
                self.record(.failure(error), for: channelId)
            }
        }
        self.inFlight[channelId] = task
        return task
    }

    private func record(_ result: Result<[YouTubeChannelUpload], any Error>, for channelId: String) {
        let now = self.now()
        var state = self.channels[channelId] ?? ChannelState(validUntil: now)
        switch result {
        case let .success(uploads):
            state.uploads = uploads
            state.hasLoaded = true
            state.lastError = nil
            state.validUntil = now.addingTimeInterval(Self.refreshInterval)
        case let .failure(error):
            state.lastError = error
            state.validUntil = now.addingTimeInterval(Self.retryInterval)
        }
        self.channels[channelId] = state
    }

    private func acquireSlot() async {
        if self.activeFetches < Self.maxConcurrentFetches {
            self.activeFetches += 1
            return
        }
        // `releaseSlot` hands its slot straight to the next waiter.
        await withCheckedContinuation { self.waiters.append($0) }
    }

    private func releaseSlot() {
        if self.waiters.isEmpty {
            self.activeFetches -= 1
        } else {
            self.waiters.removeFirst().resume()
        }
    }
}
