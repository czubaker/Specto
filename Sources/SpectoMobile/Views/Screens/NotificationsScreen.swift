import SwiftUI

// MARK: - NotificationsToolbarItem

/// The bell on Home: a red dot once something arrived since the inbox was last opened, and the
/// inbox in a sheet. Signed out there is no inbox, and no bell. In a window with the Mac's player
/// bar, every page has the window's bell instead (`iPadWindowToolbar`).
struct NotificationsToolbarItem: ToolbarContent {
    @Environment(AuthService.self) private var authService
    @State private var playerBarPlace = PlayerBarPlace.shared

    var body: some ToolbarContent {
        if self.authService.hasPersonalAccount, !self.playerBarPlace.hasPlayerBar {
            ToolbarItem(placement: .topBarTrailing) {
                NotificationsBell()
            }
            // Drawn here, at the height of the account picture beside it (`BarControl`).
            .sharedBackgroundVisibility(.hidden)
        }
    }
}

// MARK: - NotificationsBell

private struct NotificationsBell: View {
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router

    @State private var viewModel: YouTubeNotificationsViewModel?
    /// The account the inbox was read for, as `AppServices` counts them.
    @State private var inboxGeneration: Int?
    @State private var isPresented = false

    var body: some View {
        NotificationsBellButton(unseen: self.viewModel?.unseenCount ?? 0) {
            self.isPresented = true
        }
        // Another account has another inbox. The same account's stays, with its count, when Home
        // comes back to the screen, and is asked about again from there.
        .task(id: self.services.contentGeneration) {
            let generation = self.services.contentGeneration
            if self.viewModel == nil || self.inboxGeneration != generation {
                self.viewModel = YouTubeNotificationsViewModel(client: self.services.youtubeClient)
                self.inboxGeneration = generation
            }
            await self.viewModel?.poll()
        }
        .sheet(isPresented: self.$isPresented) {
            if let viewModel = self.viewModel {
                NotificationsSheet(viewModel: viewModel) { video in
                    self.isPresented = false
                    self.router.open(video: video)
                }
            }
        }
    }
}

// MARK: - NotificationsBellButton

/// The bell itself: red, with a badge, while something is new.
struct NotificationsBellButton: View {
    let unseen: Int
    let action: () -> Void

    var body: some View {
        Button {
            self.action()
        } label: {
            Image(systemName: self.unseen > 0 ? "bell.badge" : "bell")
                .font(.system(size: 17, weight: .medium))
                .symbolRenderingMode(self.unseen > 0 ? .palette : .monochrome)
                .foregroundStyle(self.unseen > 0 ? AnyShapeStyle(.red) : AnyShapeStyle(.primary), .primary)
                .contentTransition(.symbolEffect(.replace))
                .barControlGlass(isRound: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Notifications"))
        .accessibilityValue(self.unseen > 0 ? String(localized: "\(self.unseen) new") : "")
    }
}

// MARK: - NotificationsSheet

/// YouTube's notifications, newest first. Opening the list marks what it shows as seen on this
/// device; nothing is marked read on YouTube.
struct NotificationsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let viewModel: YouTubeNotificationsViewModel
    let open: (YouTubeVideo) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(self.viewModel.notifications) { notification in
                        NotificationRow(notification: notification, isNew: self.viewModel.isNew(notification)) {
                            self.open(notification.video)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .overlay {
                if self.viewModel.notifications.isEmpty {
                    self.emptyState
                }
            }
            .animation(.easeOut(duration: 0.2), value: self.viewModel.notifications.isEmpty)
            .navigationTitle(String(localized: "Notifications"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.dismiss()
                    }
                }
            }
            .task {
                await self.viewModel.open()
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if self.viewModel.didFail {
            ContentUnavailableView(String(localized: "Couldn’t load notifications."), systemImage: "exclamationmark.triangle")
        } else if self.viewModel.isLoading {
            ProgressView()
        } else {
            ContentUnavailableView(String(localized: "No notifications"), systemImage: "bell.slash")
        }
    }
}

// MARK: - NotificationRow

private struct NotificationRow: View {
    let notification: YouTubeNotification
    let isNew: Bool
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .fill(PackageResourceLookup.brandAccent)
                    .opacity(self.isNew ? 1 : 0)
                    .frame(width: 8, height: 8)
                    .padding(.top, 26)
                    .accessibilityHidden(true)
                RemoteImage(url: self.notification.thumbnailURL, targetSize: CGSize(width: 224, height: 126))
                    .frame(width: 112, height: 63)
                    .clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(self.notification.message)
                        .font(.subheadline.weight(self.isNew ? .semibold : .regular))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if let time = self.notification.sentTimeText {
                        Text(time)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, 16)
            .padding(.vertical, 9)
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
