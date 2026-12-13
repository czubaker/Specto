import Observation
import SwiftUI

// MARK: - HomePart

/// One of the parts Home is made of. Settings puts them in order and can leave any of them out.
enum HomePart: String, CaseIterable, Identifiable {
    /// The videos begun and not finished.
    case continueWatching
    /// What YouTube sorts its suggestions into: the feed's own shelves and its topics.
    case categories
    /// The feed itself.
    case recommendations

    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .continueWatching: String(localized: "Continue Watching")
        case .categories: String(localized: "Categories")
        case .recommendations: String(localized: "Recommendations")
        }
    }

    var systemImage: String {
        switch self {
        case .continueWatching: "clock.arrow.circlepath"
        case .categories: "square.grid.2x2"
        case .recommendations: "play.rectangle.on.rectangle"
        }
    }
}

extension SettingsManager {
    /// Every part of Home, top to bottom, shown or not. A part the stored order does not name
    /// (one a later version added) goes to the end, and a name that is no part is dropped.
    var homeParts: [HomePart] {
        get {
            var parts: [HomePart] = []
            for part in self.homePartNames.compactMap(HomePart.init(rawValue:)) where !parts.contains(part) {
                parts.append(part)
            }
            return parts + HomePart.allCases.filter { !parts.contains($0) }
        }
        set {
            self.homePartNames = newValue.map(\.rawValue)
        }
    }

    /// The parts of Home that are on screen, top to bottom.
    var shownHomeParts: [HomePart] {
        self.homeParts.filter { self.showsHomePart($0) }
    }

    func showsHomePart(_ part: HomePart) -> Bool {
        !self.hiddenHomePartNames.contains(part.rawValue)
    }

    /// Shows a part or leaves it out. The last part on screen stays: Home is never empty.
    func setShowsHomePart(_ part: HomePart, _ shows: Bool) {
        var hidden = self.hiddenHomePartNames.filter { $0 != part.rawValue }
        if !shows {
            guard self.shownHomeParts != [part] else { return }
            hidden.append(part.rawValue)
        }
        self.hiddenHomePartNames = hidden
    }
}

extension [YouTubeVideo] {
    /// These videos as a feed shows them: without the ones only a channel's paying members can
    /// watch, while Settings leaves those out. Read in a view's body, so the setting redraws it.
    @MainActor var forFeed: [YouTubeVideo] {
        SettingsManager.shared.hidesMembersOnlyVideos ? self.filter { !$0.isMembersOnly } : self
    }
}

// MARK: - HomeCategory

/// A category Home offers as a button: a shelf the feed came with, or one of its topics.
struct HomeCategory: Identifiable, Hashable {
    /// The identity of its rail among the feed's sections.
    let id: String
    let title: String
    /// What asks YouTube for a topic's videos. A category whose rail is loaded needs none.
    let continuation: String?

    /// The categories of a feed: the rails it has, then the topics whose rails are not loaded.
    static func all(sections: [YouTubeHomeSection], topics: [YouTubeHomeChip]) -> [HomeCategory] {
        var categories: [HomeCategory] = []
        var seen: Set<String> = []
        for section in sections where section.kind != .continueWatching && seen.insert(section.id).inserted {
            categories.append(HomeCategory(id: section.id, title: section.title, continuation: nil))
        }
        for topic in topics {
            // A topic's rail is named after it (`YouTubeHomeViewModel`).
            let id = "topic-\(topic.title)"
            if seen.insert(id).inserted {
                categories.append(HomeCategory(id: id, title: topic.title, continuation: topic.continuation))
            }
        }
        return categories
    }
}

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
