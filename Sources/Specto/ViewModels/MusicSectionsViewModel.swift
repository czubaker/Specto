import Foundation
import Observation
import os

// MARK: - MusicSectionsViewModel

/// View model of the YouTube Music pages made of shelves alone: Explore, Charts, Moods & Genres
/// and New Releases.
@MainActor
@Observable
class MusicSectionsViewModel {
    enum Page: String, CaseIterable {
        case explore
        case charts
        case moodsAndGenres
        case newReleases
    }

    let page: Page

    /// Current loading state.
    private(set) var loadingState: LoadingState = .idle

    /// Sections to display.
    private(set) var sections: [HomeSection] = []

    /// Whether more sections are available to load.
    private(set) var hasMoreSections: Bool = true

    /// The API client (exposed for navigation to detail views).
    let client: any YTMusicClientProtocol
    private let logger = DiagnosticsLogger.api

    /// Raised by every request for the page's start: an answer to an earlier one is dropped.
    private var loadGeneration = 0

    init(page: Page, client: any YTMusicClientProtocol) {
        self.page = page
        self.client = client
    }

    /// Loads the page's first sections.
    func load() async {
        guard self.loadingState != .loading else { return }
        await self.loadFirstSections()
    }

    /// Starts the page over, also while it loads: after an account switch the answer on its way
    /// is the other account's.
    func refresh() async {
        self.sections = []
        self.hasMoreSections = true
        await self.loadFirstSections()
    }

    private func loadFirstSections() async {
        self.loadGeneration += 1
        let generation = self.loadGeneration
        self.loadingState = .loading
        self.logger.info("Loading \(self.page.rawValue, privacy: .public) content")

        do {
            let response = try await self.requestFirstSections()
            guard generation == self.loadGeneration else { return }
            self.sections = self.shown(response.sections)
            self.hasMoreSections = self.clientHasMoreSections
            self.loadingState = .loaded
            let sectionCount = self.sections.count
            self.logger.info("Loaded \(self.page.rawValue, privacy: .public) content: \(sectionCount) sections")
        } catch is CancellationError {
            guard generation == self.loadGeneration else { return }
            // Task was cancelled (e.g., user navigated away) — reset to idle so it can retry
            self.logger.debug("Cancelled loading \(self.page.rawValue, privacy: .public)")
            self.loadingState = .idle
        } catch {
            guard generation == self.loadGeneration else { return }
            self.logger.error("Failed to load \(self.page.rawValue, privacy: .public): \(error.localizedDescription)")
            self.loadingState = .error(LoadingError(from: error))
        }
    }

    /// Loads one additional continuation page on explicit user demand.
    func loadMore() async {
        guard self.hasMoreSections, self.loadingState == .loaded else { return }

        let generation = self.loadGeneration
        self.loadingState = .loadingMore
        defer {
            if generation == self.loadGeneration {
                self.loadingState = .loaded
            }
        }

        do {
            let additionalSections = try await self.requestMoreSections()
            guard generation == self.loadGeneration else { return }
            if let additionalSections {
                self.sections.append(contentsOf: self.shown(additionalSections))
                self.hasMoreSections = self.clientHasMoreSections
                self.logger.info("Loaded \(additionalSections.count) more \(self.page.rawValue, privacy: .public) sections")
            } else {
                self.hasMoreSections = false
            }
        } catch is CancellationError {
            self.logger.debug("Cancelled loading more \(self.page.rawValue, privacy: .public)")
        } catch {
            self.logger.warning("Failed to load more \(self.page.rawValue, privacy: .public): \(error.localizedDescription)")
        }
    }

    /// Explore leaves out its Charts shelf, which has a page of its own in the sidebar.
    private func shown(_ sections: [HomeSection]) -> [HomeSection] {
        guard self.page == .explore else { return sections }
        return sections.filter { $0.title.lowercased() != "charts" }
    }

    // MARK: - Requests

    private func requestFirstSections() async throws -> HomeResponse {
        switch self.page {
        case .explore: try await self.client.getExplore()
        case .charts: try await self.client.getCharts()
        case .moodsAndGenres: try await self.client.getMoodsAndGenres()
        case .newReleases: try await self.client.getNewReleases()
        }
    }

    private func requestMoreSections() async throws -> [HomeSection]? {
        switch self.page {
        case .explore: try await self.client.getExploreContinuation()
        case .charts: try await self.client.getChartsContinuation()
        case .moodsAndGenres: try await self.client.getMoodsAndGenresContinuation()
        case .newReleases: try await self.client.getNewReleasesContinuation()
        }
    }

    private var clientHasMoreSections: Bool {
        switch self.page {
        case .explore: self.client.hasMoreExploreSections
        case .charts: self.client.hasMoreChartsSections
        case .moodsAndGenres: self.client.hasMoreMoodsAndGenresSections
        case .newReleases: self.client.hasMoreNewReleasesSections
        }
    }
}

// MARK: - ExploreViewModel

final class ExploreViewModel: MusicSectionsViewModel {
    init(client: any YTMusicClientProtocol) {
        super.init(page: .explore, client: client)
    }
}

// MARK: - ChartsViewModel

final class ChartsViewModel: MusicSectionsViewModel {
    init(client: any YTMusicClientProtocol) {
        super.init(page: .charts, client: client)
    }
}

// MARK: - MoodsAndGenresViewModel

final class MoodsAndGenresViewModel: MusicSectionsViewModel {
    init(client: any YTMusicClientProtocol) {
        super.init(page: .moodsAndGenres, client: client)
    }
}

// MARK: - NewReleasesViewModel

final class NewReleasesViewModel: MusicSectionsViewModel {
    init(client: any YTMusicClientProtocol) {
        super.init(page: .newReleases, client: client)
    }
}
