import Foundation
import Testing
@testable import Specto

// MARK: - ChannelTabFixture

/// Channel browse shapes verified with api-explorer in November 2026
/// (tokens, params, and IDs are placeholders).
private enum ChannelTabFixture {
    static func tab(_ title: String, path: String, params: String, selected: Bool = false, content: [String: Any]? = nil) -> [String: Any] {
        var renderer: [String: Any] = [
            "title": title,
            "selected": selected,
            "endpoint": [
                "browseEndpoint": ["browseId": "UCtest", "params": params],
                "commandMetadata": ["webCommandMetadata": ["url": "/@test/\(path)"]],
            ],
        ]
        if let content {
            renderer["content"] = content
        }
        return ["tabRenderer": renderer]
    }

    static func videoLockup(_ id: String) -> [String: Any] {
        [
            "richItemRenderer": [
                "content": [
                    "lockupViewModel": [
                        "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
                        "contentId": id,
                        "rendererContext": ["commandContext": ["onTap": ["innertubeCommand": ["watchEndpoint": ["videoId": id]]]]],
                        "metadata": ["lockupMetadataViewModel": ["title": ["content": "Video \(id)"]]],
                    ],
                ],
            ],
        ]
    }

    static func continuationItem(_ token: String) -> [String: Any] {
        ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": token]]]]
    }

    static func chipBar(selected: String) -> [String: Any] {
        [
            "chipBarViewModel": [
                "chips": ["Latest", "Popular", "Oldest"].map { title in
                    [
                        "chipViewModel": [
                            "text": title,
                            "selected": title == selected,
                            "tapCommand": ["innertubeCommand": ["continuationCommand": ["token": "mock-sort-\(title)"]]],
                        ],
                    ]
                },
            ],
        ]
    }

    /// The bar of a channel that offers filters (verified with api-explorer on a channel with
    /// memberships, December 2026): the sorts in a drop-down chip named after the one in use,
    /// then a chip for each filter.
    static func chipBarWithFilters(sortedBy sort: String, filteredBy filter: String? = nil) -> [String: Any] {
        let sorts: [[String: Any]] = ["Latest", "Popular", "Oldest"].map { title in
            var item: [String: Any] = [
                "title": ["content": title],
                "entityKey": ":\(title)",
                "rendererContext": ["commandContext": ["onTap": ["innertubeCommand": ["commandExecutorCommand": ["commands": [
                    ["entityUpdateCommand": ["entityBatchUpdate": ["mutations": [] as [Any]]]],
                    ["continuationCommand": ["token": "mock-sort-\(title)", "request": "CONTINUATION_REQUEST_TYPE_BROWSE"]],
                ]]]]]],
            ]
            if title == sort {
                item["isSelected"] = true
            }
            return ["listItemViewModel": item]
        }
        let dropDown: [String: Any] = [
            "chipViewModel": [
                "text": sort,
                "displayType": "CHIP_VIEW_MODEL_DISPLAY_TYPE_DROP_DOWN",
                "tapCommand": ["innertubeCommand": ["showSheetCommand": ["panelLoadingStrategy": ["inlineContent": [
                    "sheetViewModel": ["content": ["listViewModel": ["listItems": sorts]]],
                ]]]]],
            ],
        ]
        let filterTitles: [String] = ["Members only", "Public"]
        let filters: [[String: Any]] = filterTitles.map { title in
            [
                "chipViewModel": [
                    "text": title,
                    "selected": title == filter,
                    "tapCommand": ["innertubeCommand": ["continuationCommand": ["token": "mock-filter-\(title)"]]],
                ],
            ]
        }
        return ["chipBarViewModel": ["chips": [dropDown] + filters]]
    }

    static func browse(tabs: [[String: Any]]) -> [String: Any] {
        ["contents": ["twoColumnBrowseResultsRenderer": ["tabs": tabs]]]
    }

    static var videosTab: [String: Any] {
        self.browse(tabs: [
            self.tab("Home", path: "featured", params: "mock-home"),
            self.tab("Videos", path: "videos", params: "mock-videos", selected: true, content: [
                "richGridRenderer": [
                    "header": self.chipBar(selected: "Latest"),
                    "contents": [self.videoLockup("v1"), self.videoLockup("v2"), self.continuationItem("mock-next")],
                ],
            ]),
            self.tab("Shorts", path: "shorts", params: "mock-shorts"),
            self.tab("Live", path: "streams", params: "mock-live"),
            self.tab("Playlists", path: "playlists", params: "mock-playlists"),
            self.tab("Posts", path: "posts", params: "mock-posts"),
            self.tab("Store", path: "store", params: "mock-store"),
        ])
    }
}

// MARK: - ChannelTabParserTests

@Suite("ChannelTabParser", .tags(.parser))
struct ChannelTabParserTests {
    @Test("Tabs Specto can show come with their kinds, from their URLs; others are left out")
    func parsesTabs() {
        let tabs = ChannelTabParser.tabs(from: ChannelTabFixture.videosTab)
        let expectedKinds: [YouTubeChannelTab.Kind] = [.home, .videos, .shorts, .live, .playlists]
        #expect(tabs.map(\.kind) == expectedKinds)
        #expect(tabs.map(\.params) == ["mock-home", "mock-videos", "mock-shorts", "mock-live", "mock-playlists"])
    }

    @Test("The selected tab's page brings its videos, sorts, and next-page token")
    func parsesPage() {
        let page = ChannelTabParser.parsePage(ChannelTabFixture.videosTab)
        #expect(page.videos.map(\.videoId) == ["v1", "v2"])
        #expect(page.continuation == "mock-next")
        #expect(page.sortOptions.map(\.title) == ["Latest", "Popular", "Oldest"])
        #expect(page.sortOptions.map(\.isSelected) == [true, false, false])
        #expect(page.sortOptions[1].continuation == "mock-sort-Popular")
        // A chip for each sort: the bar has no filters.
        #expect(page.filterOptions.isEmpty)
    }

    @Test("On a channel with filters, the sorts come from the drop-down's sheet and the filters from the chips beside it")
    func parsesSortDropDownAndFilters() {
        let page = ChannelTabParser.parsePage(ChannelTabFixture.browse(tabs: [
            ChannelTabFixture.tab("Videos", path: "videos", params: "mock-videos", selected: true, content: [
                "richGridRenderer": [
                    "header": ChannelTabFixture.chipBarWithFilters(sortedBy: "Latest"),
                    "contents": [ChannelTabFixture.videoLockup("v1")],
                ],
            ]),
        ]))

        #expect(page.sortOptions.map(\.title) == ["Latest", "Popular", "Oldest"])
        #expect(page.sortOptions.map(\.isSelected) == [true, false, false])
        #expect(page.sortOptions.map(\.continuation) == ["mock-sort-Latest", "mock-sort-Popular", "mock-sort-Oldest"])
        #expect(page.filterOptions.map(\.title) == ["Members only", "Public"])
        #expect(page.filterOptions.map(\.isSelected) == [false, false])
        #expect(page.filterOptions.map(\.continuation) == ["mock-filter-Members only", "mock-filter-Public"])
    }

    @Test("A filter's reload brings the bar with the filter selected and the sort it keeps")
    func parsesFilterReload() {
        let reload: [String: Any] = [
            "onResponseReceivedActions": [
                ["reloadContinuationItemsCommand": [
                    "slot": "RELOAD_CONTINUATION_SLOT_HEADER",
                    "continuationItems": [ChannelTabFixture.chipBarWithFilters(sortedBy: "Popular", filteredBy: "Members only")],
                ]],
                ["reloadContinuationItemsCommand": [
                    "slot": "RELOAD_CONTINUATION_SLOT_BODY",
                    "continuationItems": [ChannelTabFixture.videoLockup("m1")],
                ]],
            ],
        ]

        let page = ChannelTabParser.parseContinuation(reload)

        #expect(page.videos.map(\.videoId) == ["m1"])
        #expect(page.sortOptions.first(where: \.isSelected)?.title == "Popular")
        #expect(page.filterOptions.map(\.isSelected) == [true, false])
    }

    @Test("A sort's reload brings the new selection; a next page appends")
    func parsesContinuations() {
        let reload: [String: Any] = [
            "onResponseReceivedActions": [
                ["reloadContinuationItemsCommand": ["continuationItems": [ChannelTabFixture.chipBar(selected: "Popular")]]],
                ["reloadContinuationItemsCommand": [
                    "continuationItems": [ChannelTabFixture.videoLockup("p1"), ChannelTabFixture.continuationItem("mock-popular-next")],
                ]],
            ],
        ]
        let append: [String: Any] = [
            "onResponseReceivedActions": [
                ["appendContinuationItemsAction": ["continuationItems": [ChannelTabFixture.videoLockup("v3")]]],
            ],
        ]

        let sorted = ChannelTabParser.parseContinuation(reload)
        let next = ChannelTabParser.parseContinuation(append)

        #expect(sorted.videos.map(\.videoId) == ["p1"])
        #expect(sorted.sortOptions.first(where: \.isSelected)?.title == "Popular")
        #expect(sorted.continuation == "mock-popular-next")
        #expect(next.videos.map(\.videoId) == ["v3"])
        #expect(next.continuation == nil)
    }
}

// MARK: - YouTubeChannelViewModelTabTests

@Suite("YouTubeChannelViewModel tabs", .serialized, .tags(.viewModel))
@MainActor
struct YouTubeChannelViewModelTabTests {
    private let videosTab = YouTubeChannelTab(kind: .videos, title: "Videos", params: "mock-videos")

    private func video(_ id: String) -> YouTubeVideo {
        MockYouTubeClient.makeVideo(videoId: id)
    }

    @Test("Picking a tab loads it once; the next page appends; a sort replaces")
    func loadsPagesAndSorts() async {
        let client = MockYouTubeClient()
        let sorts = [
            YouTubeChannelSortOption(title: "Latest", continuation: "mock-latest", isSelected: true),
            YouTubeChannelSortOption(title: "Popular", continuation: "mock-popular", isSelected: false),
        ]
        client.channelTabPages["mock-videos"] = YouTubeChannelTabPage(
            videos: [self.video("v1")], sortOptions: sorts, continuation: "mock-next"
        )
        client.channelTabContinuations["mock-next"] = YouTubeChannelTabPage(videos: [self.video("v2")])
        client.channelTabContinuations["mock-popular"] = YouTubeChannelTabPage(videos: [self.video("p1")])
        let model = YouTubeChannelViewModel(channelId: "UCtest", client: client)

        await model.select(self.videosTab)
        await model.select(self.videosTab)
        #expect(client.channelTabRequests == ["mock-videos"])

        await model.loadMore()
        #expect(model.page(for: self.videosTab)?.videos.map(\.videoId) == ["v1", "v2"])
        #expect(model.page(for: self.videosTab)?.continuation == nil)

        await model.selectSort(sorts[1])
        #expect(model.page(for: self.videosTab)?.videos.map(\.videoId) == ["p1"])
        // The reload brought no chips, so the old ones carry the new selection.
        #expect(model.page(for: self.videosTab)?.sortOptions.first(where: \.isSelected)?.title == "Popular")
    }

    @Test("A picked sort shows as selected at once, while its videos are on their way")
    func pickedSortShowsAtOnce() async {
        let client = MockYouTubeClient()
        let sorts = [
            YouTubeChannelSortOption(title: "Latest", continuation: "mock-latest", isSelected: true),
            YouTubeChannelSortOption(title: "Popular", continuation: "mock-popular", isSelected: false),
        ]
        client.channelTabPages["mock-videos"] = YouTubeChannelTabPage(videos: [self.video("v1")], sortOptions: sorts)
        client.channelTabContinuations["mock-popular"] = YouTubeChannelTabPage(
            videos: [self.video("p1")],
            sortOptions: [
                YouTubeChannelSortOption(title: "Latest", continuation: "mock-latest", isSelected: false),
                YouTubeChannelSortOption(title: "Popular", continuation: "mock-popular", isSelected: true),
            ]
        )
        let model = YouTubeChannelViewModel(channelId: "UCtest", client: client)
        let tab = self.videosTab
        await model.select(tab)
        #expect(!model.isApplyingPick(for: tab))

        var pageOnTheWay: YouTubeChannelTabPage?
        var wasApplying = false
        client.beforeChannelTabContinuationReturn = { _ in
            pageOnTheWay = model.page(for: tab)
            wasApplying = model.isApplyingPick(for: tab)
        }
        await model.selectSort(sorts[1])

        // On the way: the chip had moved, over the videos of the sort before.
        #expect(pageOnTheWay?.sortOptions.first(where: \.isSelected)?.title == "Popular")
        #expect(pageOnTheWay?.videos.map(\.videoId) == ["v1"])
        #expect(wasApplying)
        #expect(model.page(for: tab)?.videos.map(\.videoId) == ["p1"])
        #expect(model.page(for: tab)?.sortOptions.first(where: \.isSelected)?.title == "Popular")
        #expect(!model.isApplyingPick(for: tab))
    }

    @Test("A sort that fails leaves the chips as YouTube last sent them")
    func failedSortLeavesTheChips() async {
        let client = MockYouTubeClient()
        let sorts = [
            YouTubeChannelSortOption(title: "Latest", continuation: "mock-latest", isSelected: true),
            YouTubeChannelSortOption(title: "Popular", continuation: "mock-popular", isSelected: false),
        ]
        client.channelTabPages["mock-videos"] = YouTubeChannelTabPage(videos: [self.video("v1")], sortOptions: sorts)
        let model = YouTubeChannelViewModel(channelId: "UCtest", client: client)
        await model.select(self.videosTab)

        client.error = URLError(.notConnectedToInternet)
        await model.selectSort(sorts[1])

        #expect(model.page(for: self.videosTab)?.sortOptions.first(where: \.isSelected)?.title == "Latest")
        #expect(model.page(for: self.videosTab)?.videos.map(\.videoId) == ["v1"])
        #expect(!model.isApplyingPick(for: self.videosTab))
    }

    @Test("A filter goes on at once, and picking it while selected takes it off again")
    func filterGoesOnAndOff() async throws {
        let client = MockYouTubeClient()
        func filters(membersOnly: Bool) -> [YouTubeChannelFilterOption] {
            [
                // As YouTube sends them: a filter's token makes the change its chip offers.
                YouTubeChannelFilterOption(
                    title: "Members only", continuation: membersOnly ? "mock-members-off" : "mock-members-on", isSelected: membersOnly
                ),
                YouTubeChannelFilterOption(title: "Public", continuation: "mock-public-on", isSelected: false),
            ]
        }
        let sorts = [YouTubeChannelSortOption(title: "Latest", continuation: "mock-latest", isSelected: true)]
        client.channelTabPages["mock-videos"] = YouTubeChannelTabPage(
            videos: [self.video("v1"), self.video("m1")], sortOptions: sorts, filterOptions: filters(membersOnly: false)
        )
        client.channelTabContinuations["mock-members-on"] = YouTubeChannelTabPage(
            videos: [self.video("m1")], sortOptions: sorts, filterOptions: filters(membersOnly: true)
        )
        client.channelTabContinuations["mock-members-off"] = YouTubeChannelTabPage(
            videos: [self.video("v1"), self.video("m1")], sortOptions: sorts, filterOptions: filters(membersOnly: false)
        )
        let model = YouTubeChannelViewModel(channelId: "UCtest", client: client)
        let tab = self.videosTab
        await model.select(tab)

        var selectedOnTheWay: [String] = []
        client.beforeChannelTabContinuationReturn = { _ in
            selectedOnTheWay.append(model.page(for: tab)?.filterOptions.first(where: \.isSelected)?.title ?? "none")
        }

        let membersOnly = try #require(model.page(for: tab)?.filterOptions.first)
        await model.selectFilter(membersOnly)
        #expect(model.page(for: tab)?.videos.map(\.videoId) == ["m1"])
        #expect(model.page(for: tab)?.filterOptions.map(\.isSelected) == [true, false])
        // The sort stays where it was.
        #expect(model.page(for: tab)?.sortOptions.first(where: \.isSelected)?.title == "Latest")

        let selected = try #require(model.page(for: tab)?.filterOptions.first)
        await model.selectFilter(selected)
        #expect(model.page(for: tab)?.videos.map(\.videoId) == ["v1", "m1"])
        #expect(model.page(for: tab)?.filterOptions.map(\.isSelected) == [false, false])

        #expect(selectedOnTheWay == ["Members only", "none"])
        #expect(client.channelTabRequests == ["mock-videos", "mock-members-on", "mock-members-off"])
    }

    @Test("A pick made while another is on its way waits for that page and is made with its token")
    func pickMadeMeanwhileUsesTheNewPagesToken() async throws {
        let client = MockYouTubeClient()
        // As YouTube sends them: a sort's token keeps the filter its page has.
        func sorts(popular: Bool, tokens: String) -> [YouTubeChannelSortOption] {
            [
                YouTubeChannelSortOption(title: "Latest", continuation: "\(tokens)-latest", isSelected: !popular),
                YouTubeChannelSortOption(title: "Popular", continuation: "\(tokens)-popular", isSelected: popular),
            ]
        }
        func members(_ isOn: Bool) -> [YouTubeChannelFilterOption] {
            [YouTubeChannelFilterOption(title: "Members only", continuation: isOn ? "mock-members-off" : "mock-members-on", isSelected: isOn)]
        }
        client.channelTabPages["mock-videos"] = YouTubeChannelTabPage(
            videos: [self.video("v1")], sortOptions: sorts(popular: false, tokens: "mock-all"), filterOptions: members(false)
        )
        client.channelTabContinuations["mock-members-on"] = YouTubeChannelTabPage(
            videos: [self.video("m1")], sortOptions: sorts(popular: false, tokens: "mock-members"), filterOptions: members(true)
        )
        client.channelTabContinuations["mock-members-popular"] = YouTubeChannelTabPage(
            videos: [self.video("m2")], sortOptions: sorts(popular: true, tokens: "mock-members"), filterOptions: members(true)
        )
        // Popular without the filter: what the first page's token would bring.
        client.channelTabContinuations["mock-all-popular"] = YouTubeChannelTabPage(
            videos: [self.video("p1")], sortOptions: sorts(popular: true, tokens: "mock-all"), filterOptions: members(false)
        )
        let model = YouTubeChannelViewModel(channelId: "UCtest", client: client)
        let tab = self.videosTab
        await model.select(tab)

        var pageWithBothPicks: YouTubeChannelTabPage?
        client.beforeChannelTabContinuationReturn = { token in
            guard token == "mock-members-on", let popular = model.page(for: tab)?.sortOptions.last else { return }
            // Popular is picked while the filter's page is still on its way.
            await model.selectSort(popular)
            pageWithBothPicks = model.page(for: tab)
        }
        let membersOnly = try #require(model.page(for: tab)?.filterOptions.first)
        await model.selectFilter(membersOnly)

        // Both chips had moved at once.
        #expect(pageWithBothPicks?.filterOptions.first?.isSelected == true)
        #expect(pageWithBothPicks?.sortOptions.first(where: \.isSelected)?.title == "Popular")
        // The sort was asked for with the filtered page's token, so the filter stayed on.
        #expect(client.channelTabRequests == ["mock-videos", "mock-members-on", "mock-members-popular"])
        #expect(model.page(for: tab)?.videos.map(\.videoId) == ["m2"])
        #expect(model.page(for: tab)?.filterOptions.first?.isSelected == true)
        #expect(!model.isApplyingPick(for: tab))
    }

    @Test("A sort and a filter picked while a page is on its way are both made, each with the page before it")
    func sortAndFilterPickedMeanwhileAreBothMade() async throws {
        let client = MockYouTubeClient()
        // Each page's tokens say where they lead from it.
        func page(_ video: String, popular: Bool, members: Bool, isPublic: Bool, tokens: String) -> YouTubeChannelTabPage {
            YouTubeChannelTabPage(
                videos: [self.video(video)],
                sortOptions: [
                    YouTubeChannelSortOption(title: "Latest", continuation: "\(tokens)>latest", isSelected: !popular),
                    YouTubeChannelSortOption(title: "Popular", continuation: "\(tokens)>popular", isSelected: popular),
                ],
                filterOptions: [
                    YouTubeChannelFilterOption(title: "Members only", continuation: "\(tokens)>members", isSelected: members),
                    YouTubeChannelFilterOption(title: "Public", continuation: "\(tokens)>public", isSelected: isPublic),
                ]
            )
        }
        client.channelTabPages["mock-videos"] = page("v1", popular: false, members: false, isPublic: false, tokens: "mock")
        client.channelTabContinuations["mock>members"] = page(
            "m1", popular: false, members: true, isPublic: false, tokens: "mock>members"
        )
        client.channelTabContinuations["mock>members>popular"] = page(
            "m2", popular: true, members: true, isPublic: false, tokens: "mock>members>popular"
        )
        client.channelTabContinuations["mock>members>popular>public"] = page(
            "p1", popular: true, members: false, isPublic: true, tokens: "mock>members>popular>public"
        )
        let model = YouTubeChannelViewModel(channelId: "UCtest", client: client)
        let tab = self.videosTab
        await model.select(tab)

        var pageWithAllPicks: YouTubeChannelTabPage?
        client.beforeChannelTabContinuationReturn = { token in
            guard token == "mock>members" else { return }
            // While Members only is on its way: Popular, then Public.
            if let popular = model.page(for: tab)?.sortOptions.last {
                await model.selectSort(popular)
            }
            if let isPublic = model.page(for: tab)?.filterOptions.last {
                await model.selectFilter(isPublic)
            }
            pageWithAllPicks = model.page(for: tab)
        }
        let membersOnly = try #require(model.page(for: tab)?.filterOptions.first)
        await model.selectFilter(membersOnly)

        // The chips showed the sort still picked, and the later of the two filters.
        #expect(pageWithAllPicks?.sortOptions.first(where: \.isSelected)?.title == "Popular")
        #expect(pageWithAllPicks?.filterOptions.map(\.isSelected) == [false, true])
        #expect(client.channelTabRequests == ["mock-videos", "mock>members", "mock>members>popular", "mock>members>popular>public"])
        #expect(model.page(for: tab)?.videos.map(\.videoId) == ["p1"])
        #expect(model.page(for: tab)?.sortOptions.first(where: \.isSelected)?.title == "Popular")
        #expect(model.page(for: tab)?.filterOptions.map(\.isSelected) == [false, true])
        #expect(!model.isApplyingPick(for: tab))
    }

    @Test("A failed next page waits for Try Again instead of asking again")
    func failedNextPageWaitsForRetry() async {
        let client = MockYouTubeClient()
        client.channelTabPages["mock-videos"] = YouTubeChannelTabPage(videos: [self.video("v1")], continuation: "mock-next")
        client.channelTabContinuations["mock-next"] = YouTubeChannelTabPage(videos: [self.video("v2")])
        let model = YouTubeChannelViewModel(channelId: "UCtest", client: client)
        await model.select(self.videosTab)

        client.error = URLError(.notConnectedToInternet)
        await model.loadMore()
        #expect(model.hasLoadMoreFailed)

        client.error = nil
        await model.loadMore()
        #expect(model.page(for: self.videosTab)?.videos.map(\.videoId) == ["v1"])

        await model.retryLoadMore()
        #expect(!model.hasLoadMoreFailed)
        #expect(model.page(for: self.videosTab)?.videos.map(\.videoId) == ["v1", "v2"])
    }
}
