import SwiftUI

// MARK: - VideoGrid

/// Videos in a grid that is one column on an iPhone held upright and more on anything wider.
/// Asks for the next page when its last videos scroll into view.
struct VideoGrid: View {
    let videos: [YouTubeVideo]
    var loadMore: (() async -> Void)?
    /// Sends "Not interested" and the like for one of the videos, where the page can take it
    /// away. After `loadMore`, which is the one a trailing closure means.
    var sendFeedback: ((YouTubeFeedbackAction, YouTubeVideo) -> Void)?

    /// How many videos from the end start loading the next page.
    private static let prefetchDistance = 4

    /// The list's last video when its next page was asked for: one of the last cards sets it
    /// as it comes into sight, and the grid's task does the asking.
    @State private var askedAfter: String?

    var body: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 24) {
            ForEach(Array(self.videos.enumerated()), id: \.element.id) { index, video in
                FeedVideoCard(video: video, sendFeedback: self.sendFeedback.map { send in { send($0, video) } })
                    .task {
                        if index >= self.videos.count - Self.prefetchDistance, self.loadMore != nil {
                            self.askedAfter = self.videos.last?.id
                        }
                    }
            }
        }
        .padding(.horizontal, 16)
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
}

// MARK: - VideoShelf

/// A titled row of videos that scrolls sideways, such as Continue Watching.
struct VideoShelf: View {
    let title: String
    let videos: [YouTubeVideo]
    var sendFeedback: ((YouTubeFeedbackAction, YouTubeVideo) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(self.title)
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(self.videos) { video in
                        FeedVideoCard(
                            video: video,
                            sendFeedback: self.sendFeedback.map { send in { send($0, video) } },
                            keepsCaptionHeight: true
                        )
                        .frame(width: 250)
                    }
                }
                .padding(.horizontal, 16)
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}
