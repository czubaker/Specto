import SwiftUI

// MARK: - VideoGrid

/// Videos in a grid that is one column on an iPhone held upright and more on anything wider.
/// Asks for the next page when its last videos scroll into view. In a window with the Mac's
/// player bar its cards are the Mac's size, zoomed as the Mac's are (`IPadGridZoom`).
struct VideoGrid: View {
    let videos: [YouTubeVideo]
    var loadMore: (() async -> Void)?
    /// Sends "Not interested" and the like for one of the videos, where the page can take it
    /// away. After `loadMore`, which is the one a trailing closure means.
    var sendFeedback: ((YouTubeFeedbackAction, YouTubeVideo) -> Void)?
    /// Follows the grid zoom. Search's results don't, as on the Mac.
    var zooms = true
    /// Takes a video off the list it's in, on a playlist the account can edit.
    var removal: ((YouTubeVideo) -> VideoRemoval?)?

    /// How many videos from the end start loading the next page.
    private static let prefetchDistance = 4

    /// The list's last video when its next page was asked for: one of the last cards sets it
    /// as it comes into sight, and the grid's task does the asking.
    @State private var askedAfter: String?
    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared

    /// The Mac's columns in a window with the Mac's player bar.
    private var hasMacGrid: Bool {
        self.playerBarPlace.hasPlayerBar
    }

    private var zoom: Double {
        self.zooms ? self.settings.youtubeGridZoom : YouTubeGridZoom.standard
    }

    private var columns: [GridItem] {
        self.hasMacGrid ? YouTubeGridZoom.columns(zoom: self.zoom) : Self.columns
    }

    var body: some View {
        // The Mac's rows are 20 points apart.
        LazyVGrid(columns: self.columns, alignment: .leading, spacing: self.hasMacGrid ? 20 : 24) {
            ForEach(Array(self.videos.enumerated()), id: \.element.id) { index, video in
                FeedVideoCard(
                    video: video,
                    sendFeedback: self.sendFeedback.map { send in { send($0, video) } },
                    removal: self.removal?(video)
                )
                .task {
                    if index >= self.videos.count - Self.prefetchDistance, self.loadMore != nil {
                        self.askedAfter = self.videos.last?.id
                    }
                }
            }
        }
        .pageSideInset()
        .iPadZoomingGrid(self.zooms)
        #if DEBUG
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                guard IPadGridZoomCheck.tracesGrid, self.hasMacGrid else { return }
                DiagnosticsLogger.ui.info(
                    "Test run: grid \(Int(width), privacy: .public) wide, zoom \(self.zoom, privacy: .public), \(Self.columnCount(width: width - 32, columns: self.columns), privacy: .public) columns"
                )
            }
            .onChange(of: self.zoom) { _, zoom in
                guard IPadGridZoomCheck.tracesGrid, self.hasMacGrid else { return }
                DiagnosticsLogger.ui.info("Test run: grid zoom \(zoom, privacy: .public)")
            }
        #endif
            // The grid's task, and not the card's. A fast flick takes the card that asked off the
            // screen while the page is still on its way; asked in the card's task, the request went
            // with the card, and the list stood at its end until a card came back into sight. This
            // one goes only with the grid: a list that is put away takes no late page.
            .task(id: self.askedAfter) {
                // Run again as the grid comes back into sight: only a page that never came is
                // asked for twice.
                guard let loadMore = self.loadMore, let askedAfter = self.askedAfter,
                      askedAfter == self.videos.last?.id
                else { return }
                await loadMore()
                // Asked and answered, with a page or without one (the list was busy, or the request
                // failed): the next card to come into sight near the end asks again.
                if !Task.isCancelled, self.askedAfter == askedAfter {
                    self.askedAfter = nil
                }
            }
    }

    private static let columns = [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: 16, alignment: .top)]

    #if DEBUG
        /// How many columns an adaptive grid fits in `width`, as SwiftUI counts them.
        private static func columnCount(width: CGFloat, columns: [GridItem]) -> Int {
            guard let column = columns.first, case let .adaptive(minimum, _) = column.size else { return columns.count }
            let spacing = column.spacing ?? 8
            return max(1, Int((width + spacing) / (minimum + spacing)))
        }
    #endif
}

// MARK: - VideoShelf

/// A titled row of videos that scrolls sideways, such as Continue Watching.
struct VideoShelf: View {
    let title: String
    let videos: [YouTubeVideo]
    var sendFeedback: ((YouTubeFeedbackAction, YouTubeVideo) -> Void)?

    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared

    /// The Mac's rail cards, zoomed with its grids, in a window with the Mac's player bar.
    private var cardWidth: CGFloat {
        self.playerBarPlace.hasPlayerBar ? YouTubeGridZoom.railCardWidth(zoom: self.settings.youtubeGridZoom) : 250
    }

    var body: some View {
        if self.playerBarPlace.hasPlayerBar {
            self.macShelf
        } else {
            self.shelf
        }
    }

    /// The Mac's rail (`CarouselShelfSection`, as its Home draws one), with the Mac's cards.
    /// Without its paging arrows: they show under a pointer, and a finger swipes the rail.
    private var macShelf: some View {
        CarouselShelfSection(
            accessibilityLabel: self.title,
            items: self.videos,
            itemAlignment: .top,
            showsControls: false,
            contentInset: DetailContentLayout.horizontalInset
        ) {
            Text(self.title)
                .font(.title2)
                .fontWeight(.semibold)
        } itemContent: { video in
            FeedVideoCard(
                video: video,
                sendFeedback: self.sendFeedback.map { send in { send($0, video) } },
                keepsCaptionHeight: true
            )
            .frame(width: self.cardWidth)
        }
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(self.title)
                .font(.title3.weight(.semibold))
                .pageSideInset()
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(self.videos) { video in
                        FeedVideoCard(
                            video: video,
                            sendFeedback: self.sendFeedback.map { send in { send($0, video) } },
                            keepsCaptionHeight: true
                        )
                        .frame(width: self.cardWidth)
                    }
                }
                .pageSideInset()
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}
