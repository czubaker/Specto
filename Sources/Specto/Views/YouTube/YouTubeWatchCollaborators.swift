import SwiftUI

// MARK: - YouTubeWatchCollaborators

/// The owner row of a collaboration upload: the channels' avatars stacked,
/// their names together, Subscribe… at the row's trailing end, and a list with
/// each channel and its own Subscribe button. Ported from KasetPlus
/// (github.com/Yoddikko/kasetPlus, MIT).
struct YouTubeWatchCollaborators: View {
    let title: String
    let collaborators: [VideoCollaborator]
    /// Off when the user hid the channel: only Subscribe… shows.
    let showsChannels: Bool
    /// Off when the user hid subscriber counts.
    let showsSubscribers: Bool
    let allowsSubscribing: Bool
    let client: any YouTubeClientProtocol
    let openChannel: (String) -> Void

    /// The control that opened the list: its popover points at it, at either
    /// end of the row.
    @State private var listSource: ListSource?
    @State private var hoveredChannelID: String?

    private enum ListSource {
        case channels
        case subscribe
    }

    var body: some View {
        YouTubeWatchChannelRow {
            if self.showsChannels {
                self.channelsButton
                    .popover(isPresented: self.showsList(from: .channels), arrowEdge: .bottom) {
                        self.popoverList
                    }
            }
        } actions: {
            if self.allowsSubscribing {
                Button {
                    self.listSource = .subscribe
                } label: {
                    Text(String(localized: "Subscribe…"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .compatGlass(interactive: true, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: self.showsList(from: .subscribe), arrowEdge: .bottom) {
                    self.popoverList
                }
            }
        }
    }

    private func showsList(from source: ListSource) -> Binding<Bool> {
        Binding(
            get: { self.listSource == source },
            set: { isShown in
                if isShown {
                    self.listSource = source
                } else if self.listSource == source {
                    self.listSource = nil
                }
            }
        )
    }

    private var popoverList: some View {
        self.list
            // A click closes the popover without a hover exit.
            .onDisappear { self.hoveredChannelID = nil }
    }

    private var channelsButton: some View {
        Button {
            self.listSource = .channels
        } label: {
            HStack(spacing: 10) {
                self.avatarStack
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(String(localized: "\(self.collaborators.count) channels"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(String(localized: "Collaborators"))
    }

    private var avatarStack: some View {
        HStack(spacing: -12) {
            ForEach(self.collaborators.prefix(3)) { collaborator in
                self.avatar(collaborator.avatarURL, size: 36)
                    .overlay(Circle().stroke(.background, lineWidth: 2))
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: "Collaborators"))
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
            ForEach(self.collaborators) { collaborator in
                self.row(collaborator)
            }
        }
        .padding(.bottom, 10)
        .frame(width: 400)
    }

    private func row(_ collaborator: VideoCollaborator) -> some View {
        HStack(spacing: 10) {
            Button {
                self.listSource = nil
                self.openChannel(collaborator.channelId)
            } label: {
                HStack(spacing: 10) {
                    self.avatar(collaborator.avatarURL, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(collaborator.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            if collaborator.isVerified {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(String(localized: "Verified"))
                            }
                        }
                        if let detail = self.showsSubscribers ? collaborator.detail : collaborator.handle {
                            Text(detail)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHovered in
                if isHovered {
                    self.hoveredChannelID = collaborator.channelId
                } else if self.hoveredChannelID == collaborator.channelId {
                    self.hoveredChannelID = nil
                }
            }

            if self.allowsSubscribing {
                YouTubePlayerBarSubscribeButton(channelId: collaborator.channelId, client: self.client)
            }
        }
        // The row's channel opens on a click: highlight it on hover, as the
        // notifications inbox does its rows.
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            self.hoveredChannelID == collaborator.channelId ? Color.primary.opacity(0.06) : Color.clear,
            in: .rounded(CornerRadius.medium)
        )
        .padding(.horizontal, 6)
    }

    private func avatar(_ url: URL?, size: CGFloat) -> some View {
        CachedAsyncImage(url: url, targetSize: CGSize(width: size, height: size)) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            Circle().fill(.quaternary)
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}
