import SwiftUI

// MARK: - HomeScreen

/// Home: YouTube's recommendations, with Continue Watching and the other shelves on top.
struct HomeScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    @State private var viewModel: YouTubeHomeViewModel?
    /// What was on screen when a pull to refresh began, shown until the new feed is in.
    @State private var beforeRefresh: HomeSnapshot?

    var body: some View {
        RefreshableScrollView {
            await self.refresh()
        } content: {
            if let viewModel = self.viewModel {
                HomeContent(viewModel: viewModel, beforeRefresh: self.beforeRefresh)
            }
        }
        .overlay(alignment: .top) {
            if let viewModel = self.viewModel {
                FeedbackToastOverlay(viewModel: viewModel)
            }
        }
        .navigationTitle(String(localized: "Home"))
        .toolbar {
            ModeToolbarItem()
            NotificationsToolbarItem()
            AccountToolbarItem()
        }
        .task(id: self.authService.state.isInitializing) {
            if self.viewModel == nil {
                self.viewModel = YouTubeHomeViewModel(client: self.services.youtubeClient)
            }
            // Asked before the saved sign-in has been read, YouTube answers as to a stranger,
            // with no feed. Continue Watching, asked for a moment later and by then signed in,
            // was all the page had after a cold launch.
            guard !self.authService.state.isInitializing else { return }
            await self.viewModel?.load()
        }
    }

    private func refresh() async {
        guard let viewModel = self.viewModel, !self.authService.state.isInitializing else { return }
        // A refresh empties the feed before it loads the new one. The old feed stays up
        // meanwhile, in place of an empty page.
        self.beforeRefresh = HomeSnapshot(sections: viewModel.sections, videos: viewModel.videos)
        await viewModel.refresh()
        self.beforeRefresh = nil
    }
}

// MARK: - HomeSnapshot

/// A feed as it was on screen.
struct HomeSnapshot {
    let sections: [YouTubeHomeSection]
    let videos: [YouTubeVideo]

    var isEmpty: Bool {
        self.sections.isEmpty && self.videos.isEmpty
    }
}

// MARK: - HomeContent

/// Home's parts, in the order and of the choice Settings holds: Continue Watching, YouTube's
/// categories and the feed itself.
///
/// The categories are a row of buttons or a row of videos each. A button fills the page with
/// its category's videos, as a chip does on YouTube's own Home, until All is picked again.
private struct HomeContent: View {
    @Environment(AuthService.self) private var authService

    let viewModel: YouTubeHomeViewModel
    let beforeRefresh: HomeSnapshot?

    @State private var settings = SettingsManager.shared
    @State private var topics = HomeTopics()
    /// The category picked from the buttons. None is the feed itself.
    @State private var pickedCategoryID: String?

    var body: some View {
        let isLoadedEmpty = self.viewModel.videos.isEmpty && self.viewModel.sections.isEmpty
        // While a refresh has the feed empty, what was there before stands in for it.
        let standIn = isLoadedEmpty ? self.beforeRefresh.flatMap { $0.isEmpty ? nil : $0 } : nil
        let sections = standIn?.sections ?? self.viewModel.sections
        let parts = self.settings.shownHomeParts
        let feed = (standIn?.videos ?? self.viewModel.videos).forFeed
        // The buttons choose what stands in the feed's place. With no feed to go back to (it is
        // turned off, or YouTube recommends nothing: a guest's Home is rails only), the
        // categories stay rows of videos.
        let asButtons = self.settings.homeCategoriesAsButtons && parts.contains(.categories)
            && parts.contains(.recommendations) && !feed.isEmpty
        let categories = asButtons ? HomeCategory.all(sections: sections, topics: self.viewModel.topicChips) : []
        let picked = categories.first { $0.id == self.pickedCategoryID }
        LazyVStack(alignment: .leading, spacing: 28) {
            if isLoadedEmpty, standIn == nil {
                PageStateView(state: self.viewModel.loadingState, isEmpty: true) {
                    await self.viewModel.refresh()
                } empty: {
                    self.emptyView
                }
            } else if let picked {
                CategoryButtons(categories: categories, pickedID: picked.id, pick: self.pick)
                self.videos(of: picked, in: sections)
                    .id(picked.id)
                    .transition(.opacity)
            } else {
                ForEach(parts) { part in
                    switch part {
                    case .continueWatching:
                        // The account's own history, so nothing is left out of it.
                        if let rail = sections.first(where: { $0.kind == .continueWatching }) {
                            VideoShelf(title: rail.title, videos: rail.videos, sendFeedback: self.sendFeedback)
                        }
                    case .categories:
                        if !asButtons {
                            ForEach(sections.filter { $0.kind != .continueWatching }) { section in
                                VideoShelf(title: section.title, videos: section.videos.forFeed, sendFeedback: self.sendFeedback)
                            }
                        } else if !categories.isEmpty {
                            CategoryButtons(categories: categories, pickedID: nil, pick: self.pick)
                        }
                    case .recommendations:
                        VideoGrid(videos: feed, loadMore: {
                            if self.viewModel.hasMoreVideos {
                                await self.viewModel.loadMore()
                            }
                        }, sendFeedback: self.sendFeedback)
                        LoadingMoreFooter(isLoading: self.viewModel.loadingState == .loadingMore)
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .arrives(!isLoadedEmpty || standIn != nil)
        // A card sent away, or brought back, moves its neighbours rather than jumping them.
        .animation(.smooth(duration: 0.3), value: self.viewModel.lastDismissal?.id)
        .animation(.smooth(duration: 0.3), value: picked?.id)
        .animation(.smooth(duration: 0.3), value: parts)
        .task(id: picked) {
            if let picked {
                await self.topics.load(picked, client: self.viewModel.client)
            }
        }
        // A new feed has topics of its own: the old ones' tokens ask for nothing any more.
        .onChange(of: self.viewModel.topicChips.map(\.continuation)) {
            self.topics.reset()
        }
    }

    private func pick(_ category: HomeCategory?) {
        guard category?.id != self.pickedCategoryID else { return }
        HapticService.toggle()
        self.pickedCategoryID = category?.id
    }

    /// A category's videos: its rail's when the feed loaded one, or else asked for by name.
    @ViewBuilder
    private func videos(of category: HomeCategory, in sections: [YouTubeHomeSection]) -> some View {
        if let videos = sections.first(where: { $0.id == category.id })?.videos ?? self.topics.videos[category.id] {
            let shown = videos.forFeed
            if shown.isEmpty {
                ContentUnavailableView(String(localized: "Nothing here right now"), systemImage: "square.grid.2x2")
                    .frame(maxWidth: .infinity)
            } else {
                VideoGrid(videos: shown)
            }
        } else {
            PageStateView(state: self.topics.state(for: category), isEmpty: false) {
                await self.topics.load(category, client: self.viewModel.client)
            } empty: {
                EmptyView()
            }
        }
    }

    private func sendFeedback(_ action: YouTubeFeedbackAction, for video: YouTubeVideo) {
        Task {
            await self.viewModel.sendFeedback(action, for: video)
        }
    }

    @ViewBuilder
    private var emptyView: some View {
        if self.authService.hasPersonalAccount {
            ContentUnavailableView(
                String(localized: "Nothing to show"),
                systemImage: "play.rectangle",
                description: Text(String(localized: "Find videos, channels, and playlists."))
            )
        } else {
            // Signed out, YouTube recommends nothing until there is watch history.
            SignInPrompt(message: String(localized: "Sign in for your library"))
        }
    }
}

// MARK: - CategoryButtons

/// YouTube's categories as a row of glass buttons, All first. The picked one takes the accent.
private struct CategoryButtons: View {
    let categories: [HomeCategory]
    let pickedID: String?
    let pick: (HomeCategory?) -> Void

    var body: some View {
        GlassChoiceRow(label: String(localized: "Categories")) {
            GlassChoiceButton(title: String(localized: "All"), isPicked: self.pickedID == nil) {
                self.pick(nil)
            }
            ForEach(self.categories) { category in
                GlassChoiceButton(title: category.title, isPicked: category.id == self.pickedID) {
                    self.pick(category)
                }
            }
        }
    }
}

// MARK: - FeedbackToastOverlay

/// What Home says after "Not interested" or "Don't recommend channel": YouTube's own words for
/// it, with Undo while YouTube offers one, and a note when the feedback could not be sent.
private struct FeedbackToastOverlay: View {
    let viewModel: YouTubeHomeViewModel

    @State private var showsFailure = false

    private static let confirmationDuration: Duration = .seconds(10)
    private static let failureDuration: Duration = .seconds(4)

    var body: some View {
        VStack(spacing: 8) {
            if let dismissal = self.viewModel.lastDismissal {
                self.confirmation(dismissal)
                    // The time to undo does not run out under a request to undo.
                    .task(id: self.viewModel.isUndoingDismissal ? nil : dismissal.id) {
                        guard !self.viewModel.isUndoingDismissal else { return }
                        try? await Task.sleep(for: Self.confirmationDuration)
                        guard !Task.isCancelled else { return }
                        self.viewModel.clearLastDismissal(id: dismissal.id)
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if self.showsFailure {
                Label(String(localized: "Couldn't send feedback to YouTube."), systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .task(id: self.viewModel.feedbackFailureCount) {
                        try? await Task.sleep(for: Self.failureDuration)
                        guard !Task.isCancelled else { return }
                        self.showsFailure = false
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 16)
        .animation(.snappy, value: self.viewModel.lastDismissal?.id)
        .animation(.snappy, value: self.showsFailure)
        .onChange(of: self.viewModel.feedbackFailureCount) {
            self.showsFailure = true
        }
    }

    private func confirmation(_ dismissal: YouTubeFeedbackDismissal) -> some View {
        HStack(spacing: 12) {
            Image(systemName: dismissal.action.systemImage)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(dismissal.action.confirmationText ?? dismissal.action.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
            Spacer(minLength: 0)
            if dismissal.canUndo {
                Button(dismissal.action.undoTitle ?? String(localized: "Undo")) {
                    HapticService.toggle()
                    Task { await self.viewModel.undoLastDismissal(id: dismissal.id) }
                }
                .font(.subheadline.weight(.semibold))
                .disabled(self.viewModel.isUndoingDismissal)
            }
            Button {
                self.viewModel.clearLastDismissal(id: dismissal.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Dismiss"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: 480)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}
