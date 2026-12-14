import SwiftUI

// MARK: - ChannelAboutSheet

/// A channel's About panel: the whole description, its links, and what YouTube lists about it
/// (its address, subscribers, videos, the day it joined), under YouTube's own headings.
struct ChannelAboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    let viewModel: YouTubeChannelViewModel
    let detail: YouTubeChannelDetail

    var body: some View {
        NavigationStack {
            ScrollView {
                self.content
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(self.detail.channel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.dismiss()
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: self.viewModel.about)
            .task {
                await self.viewModel.loadAbout()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let about = self.viewModel.about {
            VStack(alignment: .leading, spacing: 24) {
                if let description = about.description ?? self.detail.channel.descriptionSnippet, !description.isEmpty {
                    self.section(about.descriptionLabel ?? String(localized: "Description")) {
                        LinkedText(text: description, beforeNavigating: { self.dismiss() })
                            .font(.subheadline)
                            .textSelection(.enabled)
                    }
                }
                if !about.links.isEmpty {
                    self.section(about.linksLabel ?? String(localized: "Links")) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(about.links) { link in
                                self.linkRow(link)
                            }
                        }
                    }
                }
                let info = [about.channelURL].compactMap(\.self) + about.stats
                if !info.isEmpty {
                    self.section(about.moreInfoLabel ?? String(localized: "About")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(info, id: \.self) { line in
                                Text(line)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .transition(.opacity)
        } else if let error = self.viewModel.aboutError {
            ContentUnavailableView {
                Label(error.title, systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message)
            } actions: {
                if error.isRetryable {
                    Button(String(localized: "Try Again")) {
                        Task { await self.viewModel.loadAbout() }
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        } else {
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content()
        }
    }

    private func linkRow(_ link: YouTubeChannelLink) -> some View {
        Link(destination: link.url) {
            VStack(alignment: .leading, spacing: 2) {
                Text(link.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                if let displayURL = link.displayURL, displayURL != link.title {
                    Text(displayURL)
                        .font(.footnote)
                        .foregroundStyle(PackageResourceLookup.brandAccent)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
    }
}

// MARK: - ChannelNotificationsMenu

/// The bell beside Subscribed: YouTube's own choices (All, Personalized, None, in the account's
/// language) with the current one checked. A circle of glass as high as Subscribed.
struct ChannelNotificationsMenu: View {
    let preference: ChannelNotificationPreference
    let select: (ChannelNotificationPreference.Option) -> Void

    var body: some View {
        Menu {
            Picker(String(localized: "Notifications"), selection: Binding(
                get: { self.preference.current?.id ?? "" },
                set: { id in
                    if let option = self.preference.options.first(where: { $0.id == id }) {
                        self.select(option)
                    }
                }
            )) {
                ForEach(self.preference.options) { option in
                    Label(option.label, systemImage: option.level.symbolName)
                        .tag(option.id)
                }
            }
        } label: {
            Image(systemName: self.preference.currentLevel.symbolName)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))
                // The circle keeps its size, so the bell stops growing where it would leave it.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .barControlGlass(isRound: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Notifications"))
        .accessibilityValue(self.preference.current?.label ?? "")
    }
}
