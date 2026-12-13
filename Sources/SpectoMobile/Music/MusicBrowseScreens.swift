import SwiftUI

// MARK: - MusicBrowsePage

/// YouTube Music's own pages of shelves, beside Home. The Mac has them in its sidebar.
enum MusicBrowsePage: String, CaseIterable, Identifiable, Hashable {
    case explore
    case charts
    case newReleases
    case moodsAndGenres

    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .explore: String(localized: "Explore")
        case .charts: String(localized: "Charts")
        case .newReleases: String(localized: "New Releases")
        case .moodsAndGenres: String(localized: "Moods & Genres")
        }
    }

    var systemImage: String {
        switch self {
        case .explore: "globe"
        case .charts: "chart.line.uptrend.xyaxis"
        case .newReleases: "sparkles"
        case .moodsAndGenres: "theatermasks"
        }
    }

    /// The Mac's model of the page.
    @MainActor
    func model(client: any YTMusicClientProtocol) -> any MusicSectionsModel {
        switch self {
        case .explore: ExploreViewModel(client: client)
        case .charts: ChartsViewModel(client: client)
        case .newReleases: NewReleasesViewModel(client: client)
        case .moodsAndGenres: MoodsAndGenresViewModel(client: client)
        }
    }
}

// MARK: - MusicSectionsModel

/// What the Mac's models of those pages have in common: shelves, loaded a page at a time.
@MainActor
protocol MusicSectionsModel: AnyObject {
    var loadingState: LoadingState { get }
    var sections: [HomeSection] { get }
    var hasMoreSections: Bool { get }
    func load() async
    func loadMore() async
    func refresh() async
}

// MARK: - ExploreViewModel + MusicSectionsModel

extension ExploreViewModel: MusicSectionsModel {}

// MARK: - ChartsViewModel + MusicSectionsModel

extension ChartsViewModel: MusicSectionsModel {}

// MARK: - NewReleasesViewModel + MusicSectionsModel

extension NewReleasesViewModel: MusicSectionsModel {}

// MARK: - MoodsAndGenresViewModel + MusicSectionsModel

extension MoodsAndGenresViewModel: MusicSectionsModel {}

// MARK: - MoodCategoryViewModel + MusicSectionsModel

/// A mood or genre comes whole.
extension MoodCategoryViewModel: MusicSectionsModel {
    var hasMoreSections: Bool {
        false
    }

    func loadMore() async {}
}

// MARK: - MusicBrowseLinks

/// The way from YouTube Music's Home to its other pages, podcasts among them: a row of glass
/// buttons.
struct MusicBrowseLinks: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(MusicBrowsePage.allCases) { page in
                        self.link(page.title, systemImage: page.systemImage, to: .musicBrowse(page))
                    }
                    // Not shelves of music: a page of its own (`PodcastsScreen`).
                    self.link(String(localized: "Podcasts"), systemImage: "mic", to: .podcasts)
                }
                .padding(.horizontal, 16)
                // Room for the glass's own shadow, which the scroll view would cut.
                .padding(.vertical, 6)
            }
        }
        .scrollIndicators(.hidden)
        .padding(.vertical, -6)
    }

    private func link(_ title: String, systemImage: String, to route: MobileRoute) -> some View {
        Button {
            self.router.open(route)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .glassEffect(.regular.interactive(), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - MusicSectionsScreen

/// One of those pages, or a mood's: its shelves, more of them as the page is read to its end.
struct MusicSectionsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    private let title: String
    /// Charts of songs are numbered lists here, as on the Mac.
    private let listsCharts: Bool
    private let makeModel: @MainActor (any YTMusicClientProtocol) -> any MusicSectionsModel

    @State private var model: (any MusicSectionsModel)?
    /// The end of the page asked for more several times and got no new shelf.
    @State private var gaveUpOnMore = false

    init(page: MusicBrowsePage) {
        self.title = page.title
        self.listsCharts = page == .charts
        self.makeModel = { page.model(client: $0) }
    }

    init(mood: MoodCategory) {
        self.title = mood.title
        self.listsCharts = false
        self.makeModel = { MoodCategoryViewModel(category: mood, client: $0) }
    }

    var body: some View {
        RefreshableScrollView {
            self.gaveUpOnMore = false
            await self.model?.refresh()
        } content: {
            let sections = self.model?.sections ?? []
            LazyVStack(alignment: .leading, spacing: 28) {
                if sections.isEmpty {
                    PageStateView(state: self.model?.loadingState ?? .idle, isEmpty: true) {
                        await self.model?.refresh()
                    } empty: {
                        ContentUnavailableView(String(localized: "Nothing to show"), systemImage: "music.note")
                    }
                }
                ForEach(sections) { section in
                    MusicSectionShelf(section: section, listsCharts: self.listsCharts)
                }
                if self.model?.hasMoreSections == true, !sections.isEmpty, !self.gaveUpOnMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .task(id: sections.count) {
                            await self.loadMore(after: sections.count)
                        }
                }
            }
            .padding(.vertical, 12)
            .arrives(!sections.isEmpty)
        }
        .navigationTitle(self.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: self.authService.state.isInitializing) {
            // Asked before the saved sign-in has been read, the page is a stranger's.
            guard !self.authService.state.isInitializing else { return }
            if self.model == nil {
                self.model = self.makeModel(self.services.musicClient)
            }
            if self.model?.loadingState == .idle {
                await self.model?.load()
            }
        }
    }

    /// An answer without a new shelf leaves the end of the page where it is, with nothing to
    /// make it ask again; so the next one is asked for here, a few times.
    private func loadMore(after count: Int) async {
        guard let model = self.model else { return }
        for _ in 0 ..< 4 where model.hasMoreSections && model.sections.count == count {
            await model.loadMore()
            guard !Task.isCancelled else { return }
        }
        if model.hasMoreSections, model.sections.count == count {
            self.gaveUpOnMore = true
        }
    }
}
