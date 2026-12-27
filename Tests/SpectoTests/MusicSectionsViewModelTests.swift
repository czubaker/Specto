import Foundation
import Testing
@testable import Specto

// MARK: - MusicSectionsViewModelTests

/// Tests for the view model of Explore, Charts, Moods & Genres and New Releases.
@Suite(.serialized, .tags(.viewModel), .timeLimit(.minutes(1)))
@MainActor
struct MusicSectionsViewModelTests {
    typealias Page = MusicSectionsViewModel.Page

    let mockClient = MockYTMusicClient()

    // MARK: - Pages

    @Test("Initial state is idle with empty sections")
    func initialState() {
        let viewModel = ChartsViewModel(client: self.mockClient)

        #expect(viewModel.loadingState == .idle)
        #expect(viewModel.sections.isEmpty)
        #expect(viewModel.hasMoreSections == true)
    }

    @Test("Each page loads its own endpoint")
    func eachPageLoadsItsOwnEndpoint() async {
        for page in Page.allCases {
            self.answer(page, with: [page.rawValue])
        }
        let viewModels = [
            ExploreViewModel(client: self.mockClient),
            ChartsViewModel(client: self.mockClient),
            MoodsAndGenresViewModel(client: self.mockClient),
            NewReleasesViewModel(client: self.mockClient),
        ]

        for viewModel in viewModels {
            await viewModel.load()
            #expect(viewModel.loadingState == .loaded)
        }

        #expect(viewModels.map(\.titles) == [["explore"], ["charts"], ["moodsAndGenres"], ["newReleases"]])
    }

    @Test("Only Explore leaves out a Charts shelf, in every batch")
    func onlyExploreLeavesOutCharts() async {
        for page in [Page.explore, .newReleases] {
            self.answer(page, with: ["New releases", "Charts"], more: [["Charts", "Moods & genres"]])
        }
        let explore = ExploreViewModel(client: self.mockClient)
        let newReleases = NewReleasesViewModel(client: self.mockClient)

        for viewModel in [explore, newReleases] {
            await viewModel.load()
            await viewModel.loadMore()
        }

        #expect(explore.titles == ["New releases", "Moods & genres"])
        #expect(newReleases.titles == ["New releases", "Charts", "Charts", "Moods & genres"])
    }

    // MARK: - Load

    @Test("Load error sets error state")
    func loadError() async {
        self.mockClient.shouldThrowError = YTMusicError.networkError(underlying: URLError(.notConnectedToInternet))
        let viewModel = ChartsViewModel(client: self.mockClient)

        await viewModel.load()

        if case let .error(error) = viewModel.loadingState {
            #expect(!error.message.isEmpty)
            #expect(error.isRetryable)
        } else {
            Issue.record("Expected error state, got \(viewModel.loadingState)")
        }
        #expect(viewModel.sections.isEmpty)
    }

    @Test("Load does nothing while the page is already loading")
    func loadWhileLoading() async {
        let gate = AsyncGate()
        self.mockClient.chartsGate = gate
        self.answer(.charts, with: ["Section"])
        let viewModel = ChartsViewModel(client: self.mockClient)

        let firstLoad = Task { await viewModel.load() }
        while self.mockClient.getChartsCallCount == 0 {
            await Task.yield()
        }
        await viewModel.load()
        await gate.open()
        await firstLoad.value

        #expect(self.mockClient.getChartsCallCount == 1)
        #expect(viewModel.titles == ["Section"])
    }

    // MARK: - More sections

    @Test("Each batch of more sections is asked for on demand", arguments: Page.allCases)
    func loadMoreOnDemand(page: Page) async {
        self.answer(page, with: ["Initial"], more: [["Continuation 1"], ["Continuation 2"]])
        let viewModel = MusicSectionsViewModel(page: page, client: self.mockClient)

        await viewModel.load()
        #expect(viewModel.titles == ["Initial"])
        #expect(viewModel.hasMoreSections == true)
        #expect(self.continuationCallCount(page) == 0)

        await viewModel.loadMore()
        #expect(viewModel.titles == ["Initial", "Continuation 1"])
        #expect(viewModel.hasMoreSections == true)
        #expect(self.continuationCallCount(page) == 1)

        await viewModel.loadMore()
        #expect(viewModel.titles == ["Initial", "Continuation 1", "Continuation 2"])
        #expect(viewModel.hasMoreSections == false)
        #expect(viewModel.loadingState == .loaded)
        #expect(self.continuationCallCount(page) == 2)
    }

    @Test("No continuations means no more sections after load", arguments: Page.allCases)
    func noContinuations(page: Page) async {
        self.answer(page, with: ["Initial"])
        let viewModel = MusicSectionsViewModel(page: page, client: self.mockClient)

        await viewModel.load()

        #expect(viewModel.hasMoreSections == false)
        #expect(self.continuationCallCount(page) == 0)
    }

    // MARK: - Refresh

    @Test("Refresh replaces the sections and starts their continuations over", arguments: Page.allCases)
    func refresh(page: Page) async {
        self.answer(page, with: ["Old"], more: [["More"]])
        let viewModel = MusicSectionsViewModel(page: page, client: self.mockClient)
        await viewModel.load()
        await viewModel.loadMore()
        #expect(viewModel.hasMoreSections == false)

        self.answer(page, with: ["New 1", "New 2"], more: [["Even more"]])
        await viewModel.refresh()

        #expect(viewModel.loadingState == .loaded)
        #expect(viewModel.titles == ["New 1", "New 2"])
        #expect(viewModel.hasMoreSections == true)
    }

    @Test("Refresh during a load shows its own answer, not the late one")
    func refreshDuringLoad() async {
        let gate = AsyncGate()
        self.mockClient.chartsGate = gate
        self.answer(.charts, with: ["Old account"])
        let viewModel = ChartsViewModel(client: self.mockClient)
        let load = Task { await viewModel.load() }
        while self.mockClient.getChartsCallCount == 0 {
            await Task.yield()
        }

        self.mockClient.chartsGate = nil
        self.answer(.charts, with: ["New account"])
        await viewModel.refresh()
        await gate.open()
        await load.value

        #expect(viewModel.loadingState == .loaded)
        #expect(viewModel.titles == ["New account"])
        #expect(self.mockClient.getChartsCallCount == 2)
    }

    @Test("Refresh drops more sections that were on their way")
    func refreshDuringLoadMore() async {
        let gate = AsyncGate()
        self.mockClient.chartsContinuationGate = gate
        self.answer(.charts, with: ["Old account"], more: [["Old account's more"]])
        let viewModel = ChartsViewModel(client: self.mockClient)
        await viewModel.load()
        let loadMore = Task { await viewModel.loadMore() }
        while self.mockClient.getChartsContinuationCallCount == 0 {
            await Task.yield()
        }

        self.mockClient.chartsContinuationGate = nil
        self.answer(.charts, with: ["New account"], more: [["New account's more"]])
        await viewModel.refresh()
        await gate.open()
        await loadMore.value

        #expect(viewModel.loadingState == .loaded)
        #expect(viewModel.titles == ["New account"])
        #expect(viewModel.hasMoreSections == true)
    }

    // MARK: - Helpers

    private static func response(_ titles: [String]) -> HomeResponse {
        HomeResponse(sections: titles.map { TestFixtures.makeHomeSection(title: $0) })
    }

    private func answer(_ page: Page, with titles: [String], more: [[String]] = []) {
        let response = Self.response(titles)
        let continuations = more.map { Self.response($0).sections }
        switch page {
        case .explore:
            self.mockClient.exploreResponse = response
            self.mockClient.exploreContinuationSections = continuations
        case .charts:
            self.mockClient.chartsResponse = response
            self.mockClient.chartsContinuationSections = continuations
        case .moodsAndGenres:
            self.mockClient.moodsAndGenresResponse = response
            self.mockClient.moodsAndGenresContinuationSections = continuations
        case .newReleases:
            self.mockClient.newReleasesResponse = response
            self.mockClient.newReleasesContinuationSections = continuations
        }
    }

    private func continuationCallCount(_ page: Page) -> Int {
        switch page {
        case .explore: self.mockClient.getExploreContinuationCallCount
        case .charts: self.mockClient.getChartsContinuationCallCount
        case .moodsAndGenres: self.mockClient.getMoodsAndGenresContinuationCallCount
        case .newReleases: self.mockClient.getNewReleasesContinuationCallCount
        }
    }
}

private extension MusicSectionsViewModel {
    var titles: [String] {
        self.sections.map(\.title)
    }
}
