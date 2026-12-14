import SwiftUI

// MARK: - NotificationsToolbarItem

/// The bell on the first page of every YouTube tab, as the Mac has it in every toolbar: a red dot
/// once something arrived since the inbox was last opened, and the inbox in a sheet. Signed out
/// there is no inbox, and no bell. In a window with the Mac's player bar, every page has the
/// window's bell instead (`iPadWindowToolbar`).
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

/// A tab's bell, over the app's one inbox (`IPadNotificationsInbox`, which a wide window's bells
/// show too): every tab has the same count, and opening the list on one clears the dot on all.
private struct NotificationsBell: View {
    @Environment(AppRouter.self) private var router

    @State private var inbox = IPadNotificationsInbox.shared
    @State private var isPresented = false

    var body: some View {
        NotificationsBellButton(unseen: self.inbox.viewModel?.unseenCount ?? 0) {
            self.isPresented = true
        }
        .sheet(isPresented: self.$isPresented) {
            if let viewModel = self.inbox.viewModel {
                NotificationsSheet(viewModel: viewModel) { video in
                    self.isPresented = false
                    self.router.open(video: video)
                }
            }
        }
    }
}

// MARK: - NotificationsPolling

/// Asks YouTube about the inbox from one place while the tabs' bells show: in YouTube, signed
/// in, under the bottom tab bar. A wide window asks from its own (`iPadNotificationsPolling`),
/// so the two never ask together. Another account has another inbox.
struct NotificationsPolling: ViewModifier {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared

    private struct Key: Equatable {
        let isOn: Bool
        let generation: Int
    }

    func body(content: Content) -> some View {
        let isOn = !self.playerBarPlace.hasPlayerBar && !self.settings.showsMusic && self.authService.hasPersonalAccount
        content.task(id: Key(isOn: isOn, generation: self.services.contentGeneration)) {
            guard isOn else { return }
            await IPadNotificationsInbox.shared.poll(
                generation: self.services.contentGeneration,
                client: self.services.youtubeClient
            )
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
