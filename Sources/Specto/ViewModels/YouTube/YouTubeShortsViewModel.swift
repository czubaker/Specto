import Foundation
import Observation

/// View model for the dedicated Shorts surface.
///
/// Shorts ride along in the home feed response (Specto strips them from the
/// regular grid); this surfaces them on their own page.
@MainActor
@Observable
final class YouTubeShortsViewModel {
    /// Current loading state.
    private(set) var loadingState: LoadingState = .idle

    /// Shorts to display.
    private(set) var shorts: [YouTubeVideo] = []

    /// Invalidates stale in-flight loads when a newer one starts
    /// (SwiftUI restarts .task during launch/layout churn; latest wins).
    private var loadGeneration = 0

    /// The single in-flight load, shared by concurrent `load()` callers so
    /// SwiftUI `.task` restarts coalesce onto one run instead of duplicating the
    /// Shorts request.
    private var loadTask: Task<Void, Never>?

    let client: any YouTubeClientProtocol
    private let logger = DiagnosticsLogger.api

    init(client: any YouTubeClientProtocol) {
        self.client = client
    }

    func load() async {
        if case .loaded = self.loadingState {
            return
        }
        if let existing = self.loadTask {
            await existing.value
            return
        }
        self.loadGeneration += 1
        let runID = self.loadGeneration
        let task = Task { await self.performLoad(runID: runID) }
        self.loadTask = task
        await task.value
    }

    private func performLoad(runID: Int) async {
        defer {
            if self.loadGeneration == runID {
                self.loadTask = nil
            }
        }
        guard runID == self.loadGeneration, !Task.isCancelled else { return }
        self.loadingState = .loading
        do {
            let shorts = try await self.client.getShorts()
            guard runID == self.loadGeneration else { return }
            self.shorts = shorts
            self.loadingState = .loaded
        } catch {
            guard runID == self.loadGeneration else { return }
            // A cancelled load (view went away mid-flight) is not an
            // error; reset so the next task run reloads.
            if error is CancellationError {
                self.loadingState = .idle
                return
            }
            self.logger.error("Failed to load Shorts: \(error.localizedDescription)")
            self.loadingState = .error(LoadingError(from: error))
        }
    }

    func refresh() async {
        self.cancelLoad()
        self.loadingState = .idle
        self.shorts = []
        self.details = [:]
        await self.load()
    }

    // MARK: - Details

    /// What each short's watch page said, by video ID: its channel (name,
    /// avatar, ID), view count and date, and whether the account follows
    /// the channel. The feed's Shorts lockups carry none of it.
    private(set) var details: [String: WatchNextData] = [:]

    /// The channel of a short whose details are in.
    func channel(for short: YouTubeVideo) -> YouTubeChannel? {
        self.details[short.videoId]?.channel
    }

    /// Loads a short's details once from its watch page (`next`, which
    /// answers for a Short as for any video), seeds the shared subscription
    /// state with what it says, and returns them. Later calls return the
    /// loaded details and leave the shared state to the user's taps.
    @discardableResult
    func loadDetails(for videoId: String) async -> WatchNextData? {
        if let cached = self.details[videoId] {
            return cached
        }
        do {
            let data = try await self.client.getWatchNext(videoId: videoId)
            guard !Task.isCancelled else { return nil }
            self.details[videoId] = data
            self.seedSubscription(from: data)
            return data
        } catch {
            if !(error is CancellationError) {
                self.logger.error("Failed to load a Short's details: \(error.localizedDescription)")
            }
            return nil
        }
    }

    private func seedSubscription(from data: WatchNextData) {
        guard let channelId = data.channel?.channelId, let isSubscribed = data.isSubscribed else { return }
        YouTubeChannelSubscriptions.shared.seed(isSubscribed, channelId: channelId)
    }

    func cancelLoad() {
        self.loadTask?.cancel()
        self.loadTask = nil
        self.loadGeneration += 1
    }
}
