import SwiftUI

// MARK: - WatchCollaboratorsRow

/// A video uploaded by several channels: their pictures and how many they are. A tap lists
/// them, each with its page and, signed in, its own Subscribe.
struct WatchCollaboratorsRow: View {
    @Environment(AuthService.self) private var authService

    let title: String
    let collaborators: [VideoCollaborator]
    let client: any YouTubeClientProtocol
    let openChannel: (VideoCollaborator) -> Void

    @State private var showsList = false

    var body: some View {
        Button {
            self.showsList = true
        } label: {
            HStack(spacing: 12) {
                HStack(spacing: -14) {
                    ForEach(self.collaborators.prefix(3)) { collaborator in
                        ChannelAvatar(url: collaborator.avatarURL, size: 40)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(self.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(String(localized: "\(self.collaborators.count) channels"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
        .accessibilityLabel(String(localized: "Collaborators"))
        .accessibilityValue(self.title)
        .sheet(isPresented: self.$showsList) {
            self.list
                .presentationDetents([.medium, .large])
        }
    }

    private var list: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(self.collaborators) { collaborator in
                        self.row(collaborator)
                    }
                }
                .padding(16)
            }
            .navigationTitle(String(localized: "Collaborators"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.showsList = false
                    }
                }
            }
        }
    }

    private func row(_ collaborator: VideoCollaborator) -> some View {
        HStack(spacing: 12) {
            Button {
                self.showsList = false
                self.openChannel(collaborator)
            } label: {
                HStack(spacing: 12) {
                    ChannelAvatar(url: collaborator.avatarURL, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(collaborator.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if collaborator.isVerified {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(String(localized: "Verified"))
                            }
                        }
                        if let detail = collaborator.detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressableRow)
            if self.authService.hasPersonalAccount {
                let isSubscribed = YouTubeChannelSubscriptions.shared.isSubscribed(to: collaborator.channelId)
                    ?? collaborator.isSubscribed
                SubscribeButton(isSubscribed: isSubscribed, channelName: collaborator.name) {
                    await YouTubeChannelSubscriptions.shared.setSubscribed(
                        !isSubscribed,
                        channelId: collaborator.channelId,
                        client: self.client
                    )
                }
            }
        }
    }
}
