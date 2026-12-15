import Foundation
import Observation

// MARK: - HomeTopics

/// The videos of the topics picked from Home's buttons whose rails the feed had not loaded.
@MainActor
@Observable
final class HomeTopics {
    private(set) var videos: [String: [YouTubeVideo]] = [:]
    private(set) var states: [String: LoadingState] = [:]
    /// Counts the feeds, so an answer about a topic of the feed before is not kept for this one.
    private var feed = 0

    func state(for category: HomeCategory) -> LoadingState {
        self.states[category.id] ?? .idle
    }

    func load(_ category: HomeCategory, client: any YouTubeClientProtocol) async {
        guard let continuation = category.continuation, self.videos[category.id] == nil,
              self.state(for: category) != .loading
        else { return }
        self.states[category.id] = .loading
        let feed = self.feed
        do {
            let topic = try await client.getHomeTopicFeed(continuation: continuation, forceRefresh: false)
            guard feed == self.feed else { return }
            self.videos[category.id] = topic.videos
            self.states[category.id] = .loaded
        } catch {
            guard feed == self.feed else { return }
            // Another button was picked while this one loaded: it asks again when picked again.
            self.states[category.id] = Task.isCancelled ? .idle : .error(LoadingError(from: error))
        }
    }

    /// A new feed came with new topics: what was loaded belongs to the old ones.
    func reset() {
        self.feed += 1
        self.videos = [:]
        self.states = [:]
    }
}
