import SwiftUI

// MARK: - FeedVideoCard

/// A video in a feed: its thumbnail over its title, channel and numbers. Tapping opens its page.
///
/// In a window with the Mac's player bar the card drawn is the Mac's own (`VideoCard`), in this
/// button and with this menu: its sizes, badges and corners. Its text is the Mac's 13 and 11
/// points and doesn't follow the text size setting there.
struct FeedVideoCard: View {
    @Environment(AppRouter.self) private var router

    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared

    let video: YouTubeVideo
    /// Sends "Not interested" and the like for this card, on the pages that can take it away.
    var sendFeedback: ((YouTubeFeedbackAction) -> Void)?
    /// Takes the video off the playlist it's in, where the account may.
    var removal: VideoRemoval?
    /// In a row that scrolls sideways: every card is as high as the next (`VideoCaption`).
    var keepsCaptionHeight = false

    var body: some View {
        Button {
            self.router.open(video: self.video)
        } label: {
            if self.playerBarPlace.hasPlayerBar {
                VideoCard(
                    video: self.video,
                    thumbnailSize: YouTubeGridZoom.thumbnailSize(zoom: self.settings.youtubeGridZoom),
                    isInShelf: self.keepsCaptionHeight
                )
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    VideoThumbnail(video: self.video)
                    VideoCaption(video: self.video, keepsHeight: self.keepsCaptionHeight)
                        .padding(.horizontal, 2)
                }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.pressable)
        .videoMenu(self.video, sendFeedback: self.sendFeedback, removal: self.removal)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - VideoRow

/// A video in a list: a small thumbnail beside its title, as in Related or a playlist.
struct VideoRow: View {
    @Environment(AppRouter.self) private var router

    let video: YouTubeVideo
    /// Takes the video off the list it is in, where the account may.
    var removal: VideoRemoval?

    var body: some View {
        Button {
            self.router.open(video: self.video)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VideoThumbnail(video: self.video, cornerRadius: 10)
                    .frame(width: 160)
                VideoCaption(video: self.video, titleFont: .subheadline.weight(.medium))
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
        .videoMenu(self.video, removal: self.removal)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - VideoRemoval

/// "Remove from Watch Later", "Remove from Playlist": what a video's menu says and does on a
/// list the account can take it off.
struct VideoRemoval {
    let title: String
    let action: () -> Void
}

// MARK: - VideoThumbnail

/// A 16:9 thumbnail with the video's length, a live badge, and how much of it was watched.
struct VideoThumbnail: View {
    let video: YouTubeVideo
    var cornerRadius: CGFloat = 14

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                RemoteImage(url: self.video.thumbnailURL, targetSize: CGSize(width: 480, height: 270))
            }
            .overlay(alignment: .bottomTrailing) {
                self.badge
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if self.video.isMembersOnly {
                    self.membersOnlyBadge
                        .padding(6)
                }
            }
            .overlay(alignment: .bottom) {
                if let watched = self.video.watchedPercent, watched > 0 {
                    WatchedBar(fraction: Double(watched) / 100)
                }
            }
            .clipShape(.rect(cornerRadius: self.cornerRadius))
    }

    /// Green, as YouTube marks a video only the channel's members can watch. Such a video
    /// comes without a view count.
    private var membersOnlyBadge: some View {
        Label {
            Text("Members only", comment: "Badge on videos only the channel's members can watch")
        } icon: {
            Image(systemName: "star.fill")
                .imageScale(.small)
        }
        .labelStyle(.titleAndIcon)
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .foregroundStyle(.white)
        .background(Color(red: 0.18, green: 0.55, blue: 0.34), in: .rect(cornerRadius: 5))
    }

    @ViewBuilder
    private var badge: some View {
        if self.video.isLive {
            Text(String(localized: "Live"))
                .textCase(.uppercase)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .foregroundStyle(.white)
                .background(.red, in: .rect(cornerRadius: 5))
        } else if let length = self.video.lengthText {
            Text(length)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .foregroundStyle(.white)
                .background(.black.opacity(0.75), in: .rect(cornerRadius: 5))
        }
    }
}

// MARK: - WatchedBar

private struct WatchedBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.35))
                Rectangle().fill(.red)
                    .frame(width: proxy.size.width * min(max(self.fraction, 0), 1))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

// MARK: - VideoCaption

/// A video's title over "Channel · views · date".
struct VideoCaption: View {
    let video: YouTubeVideo
    var titleFont: Font = .body.weight(.medium)
    /// Takes the height of two lines of title and two of details, however short the video's
    /// own are. A row that scrolls sideways is as high as its first card; a card after it with
    /// more lines was pressed into that height, and its picture came out smaller than the rest.
    var keepsHeight = false

    var body: some View {
        if self.keepsHeight {
            // The room under the lines and not between them: the details stay under the title.
            ZStack(alignment: .topLeading) {
                self.room
                self.lines
            }
        } else {
            self.lines
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(self.video.title)
                .font(self.titleFont)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !self.details.isEmpty {
                Text(self.details)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    /// Two lines of title and two of details with nothing in them: as high as a caption gets.
    private var room: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: " ")
                .font(self.titleFont)
                .lineLimit(2, reservesSpace: true)
            Text(verbatim: " ")
                .font(.footnote)
                .lineLimit(2, reservesSpace: true)
        }
        .hidden()
    }

    private var details: String {
        [self.video.channelName, self.video.viewCountText, self.video.publishedText]
            .compactMap(\.self)
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

// MARK: - VideoMenu

/// A video's long-press menu, and the sheet its Download opens.
private struct VideoMenu: ViewModifier {
    let video: YouTubeVideo
    let sendFeedback: ((YouTubeFeedbackAction) -> Void)?
    let removal: VideoRemoval?

    @State private var choosesDownloadQuality = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                VideoMenuItems(video: self.video, sendFeedback: self.sendFeedback, removal: self.removal) {
                    self.choosesDownloadQuality = true
                }
            }
            .sheet(isPresented: self.$choosesDownloadQuality) {
                DownloadQualitySheet(video: self.video)
            }
    }
}

extension View {
    /// - Parameters:
    ///   - sendFeedback: sends "Not interested" and the like, on the pages that can take the
    ///     video away.
    ///   - removal: takes the video off the list it is in, where the account may.
    func videoMenu(
        _ video: YouTubeVideo,
        sendFeedback: ((YouTubeFeedbackAction) -> Void)? = nil,
        removal: VideoRemoval? = nil
    ) -> some View {
        self.modifier(VideoMenu(video: video, sendFeedback: sendFeedback, removal: removal))
    }
}

// MARK: - VideoMenuItems

/// What a long press on a video offers. As the Mac's card menu (`YouTubeVideoContextMenu`), Play
/// Next and Add to Queue are there with nothing playing too, where they play the video, as long
/// as it isn't a short. In a window with the Mac's player bar it also offers the rest of that
/// menu: Add to Playlist, with a checkmark on the playlists that hold it, and Report on YouTube.
private struct VideoMenuItems: View {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService
    @Environment(\.openURL) private var openURL
    @State private var playerBarPlace = PlayerBarPlace.shared

    let video: YouTubeVideo
    var sendFeedback: ((YouTubeFeedbackAction) -> Void)?
    var removal: VideoRemoval?
    let choosesDownloadQuality: () -> Void

    private var hasMacMenu: Bool {
        self.playerBarPlace.hasPlayerBar
    }

    var body: some View {
        // As the Mac decides: also with nothing playing, where they play the video; never a short.
        if !self.video.isShort {
            Button(String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
                self.queue(next: true)
            }
            Button(String(localized: "Add to Queue"), systemImage: "text.line.last.and.arrowtriangle.forward") {
                self.queue(next: false)
            }
        }
        if self.authService.hasPersonalAccount {
            Button(String(localized: "Add to Watch Later"), systemImage: "clock") {
                Task { await YouTubeVideoActions.shared.saveToWatchLater(self.video) }
            }
            if self.hasMacMenu {
                VideoAddToPlaylistMenu(video: self.video, player: self.player)
            }
        }
        if !self.video.isLive {
            DownloadMenuItems(video: self.video, choosesQuality: self.choosesDownloadQuality)
        }
        if let channelId = self.video.channelId {
            Button(String(localized: "Channel"), systemImage: "person.crop.rectangle") {
                self.router.open(.channel(id: channelId, name: self.video.channelName))
            }
        }
        // Feedback needs a signed-in account; a guest's would go nowhere.
        if let sendFeedback = self.sendFeedback, self.authService.hasPersonalAccount, !self.video.feedbackActions.isEmpty {
            Section {
                ForEach(self.video.feedbackActions, id: \.kind) { action in
                    Button(action.title, systemImage: action.systemImage) {
                        sendFeedback(action)
                    }
                }
            }
        }
        if let url = self.video.shareURL {
            Section {
                ShareLink(item: url) {
                    Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                }
                Button(String(localized: "Copy Link"), systemImage: "link") {
                    UIPasteboard.general.url = url
                }
                // YouTube's report form needs the signed-in web session, which the API client
                // doesn't hold, so reports go through the site, as on the Mac.
                if self.hasMacMenu {
                    Button(String(localized: "Report on YouTube…"), systemImage: "flag") {
                        self.openURL(url)
                    }
                }
            }
        }
        if let removal = self.removal {
            Section {
                Button(removal.title, systemImage: "minus.circle", role: .destructive, action: removal.action)
            }
        }
    }

    /// Queues the video, or, with nothing playing, plays it, as the Mac's menu does.
    private func queue(next: Bool) {
        guard self.player.currentVideo != nil else {
            self.router.open(video: self.video)
            return
        }
        if next {
            self.player.playNext(self.video)
        } else {
            self.player.addToQueue(self.video)
        }
    }
}

// MARK: - VideoAddToPlaylistMenu

/// Watch Later and the account's playlists, as the Mac's card menu lists them
/// (`YouTubePlaylistMembershipItems`): those that hold the video are checked, and picking one
/// takes it out. Loaded as the menu is built: a menu that is open doesn't take a late load.
private struct VideoAddToPlaylistMenu: View {
    let video: YouTubeVideo
    let player: YouTubePlayerService

    @State private var membership = YouTubePlaylistMembership()

    var body: some View {
        Menu {
            YouTubePlaylistMembershipItems(video: self.video, membership: self.membership, player: self.player)
        } label: {
            Label(String(localized: "Add to Playlist"), systemImage: "text.badge.plus")
        }
        .task {
            await self.membership.load(for: self.video, player: self.player)
        }
    }
}
