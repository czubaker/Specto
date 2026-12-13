import SwiftUI

// MARK: - LiveChatTeaser

/// A live video's chat on its page: a card that opens it.
struct LiveChatTeaser: View {
    let open: () -> Void

    var body: some View {
        Button(action: self.open) {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Live Chat", comment: "Header of a live stream's chat beside the video")
                    .font(.headline)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
    }
}

// MARK: - LiveChatSheet

/// A live video's chat, over the lower half of the page while the video goes on above: the
/// messages as they come, and a field to write one where the account may.
struct LiveChatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthService.self) private var authService

    let continuation: String
    let client: any YouTubeClientProtocol

    @State private var model: YouTubeLiveChatViewModel?
    @State private var draft = ""
    /// Counts the tries, so Try Again starts the chat anew.
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(self.model?.messages ?? []) { message in
                            LiveChatRow(message: message)
                                .id(message.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: self.model?.messages.last?.id) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
            }
            .overlay {
                if self.model?.messages.isEmpty ?? true {
                    self.emptyState
                }
            }
            .navigationTitle(Text("Live Chat", comment: "Header of a live stream's chat beside the video"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if self.authService.hasPersonalAccount, let model = self.model {
                    self.footer(model)
                }
            }
            .task(id: "\(self.continuation)|\(self.attempt)") {
                let model = YouTubeLiveChatViewModel(client: self.client)
                self.model = model
                await model.run(continuation: self.continuation)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if let model = self.model, model.didFail {
            ContentUnavailableView {
                Text("Couldn't load the chat.", comment: "Live chat panel when polling failed")
            } actions: {
                Button(String(localized: "Try Again")) {
                    self.attempt += 1
                }
                .buttonStyle(.glassProminent)
            }
        } else if let model = self.model, model.isFinished {
            Text("The chat has ended.", comment: "Live chat panel after the chat stops")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder
    private func footer(_ model: YouTubeLiveChatViewModel) -> some View {
        if model.canSend {
            VStack(alignment: .leading, spacing: 4) {
                self.composer(model)
                if model.sendFailed {
                    Text("Couldn't send the message.", comment: "Shown under the live chat field when posting fails")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        } else if let restriction = model.restrictionMessage {
            Label(restriction, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func composer(_ model: YouTubeLiveChatViewModel) -> some View {
        HStack(spacing: 10) {
            TextField(String(localized: "Chat…"), text: self.$draft)
                .submitLabel(.send)
                .onSubmit {
                    self.post(model)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
            Button {
                self.post(model)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.headline)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .disabled(self.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isSending)
            .accessibilityLabel(String(localized: "Send"))
        }
    }

    private func post(_ model: YouTubeLiveChatViewModel) {
        let text = self.draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task {
            if await model.send(text) {
                self.draft = ""
            }
        }
    }
}

// MARK: - LiveChatRow

/// One message: who wrote it, marked when it is the channel's owner, a moderator or a member,
/// and what they wrote.
private struct LiveChatRow: View {
    let message: YouTubeLiveChatMessage

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ChannelAvatar(url: self.message.authorAvatarURL, size: 26)
            Text(self.line)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var line: AttributedString {
        var author = AttributedString(self.message.author)
        author.font = .footnote.weight(.semibold)
        author.foregroundColor = self.authorStyle
        var text = AttributedString("  " + self.message.message)
        text.font = .subheadline
        return author + text
    }

    /// The owner in the accent, a moderator in blue, a member in green, as YouTube colors them.
    private var authorStyle: Color {
        if self.message.isOwner {
            return PackageResourceLookup.brandAccent
        }
        if self.message.isModerator {
            return .blue
        }
        if self.message.isMember {
            return Color(red: 0.18, green: 0.55, blue: 0.34)
        }
        return .secondary
    }
}
