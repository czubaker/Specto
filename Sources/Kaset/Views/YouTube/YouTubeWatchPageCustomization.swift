import SwiftUI

// MARK: - YouTubeDetailLinePickers

/// First Line and Second Line pickers for a YouTube details block, as
/// submenus in an item's context menu.
struct YouTubeDetailLinePickers: View {
    let item: YouTubePlayerBarItem

    @Bindable private var settings = SettingsManager.shared

    var body: some View {
        Picker(String(localized: "First Line"), selection: self.firstLine) {
            ForEach(YouTubePlayerBarDetailField.allCases) { field in
                Text(field.title).tag(field)
            }
        }
        .pickerStyle(.menu)

        Picker(String(localized: "Second Line"), selection: self.secondLine) {
            Text("None", comment: "No second line in a player bar details block")
                .tag(YouTubePlayerBarDetailField?.none)
            ForEach(YouTubePlayerBarDetailField.allCases) { field in
                Text(field.title).tag(YouTubePlayerBarDetailField?.some(field))
            }
        }
        .pickerStyle(.menu)
    }

    private var lines: YouTubePlayerBarDetailLines {
        self.settings.youtubePlayerBarDetails.lines(for: self.item) ?? .standard
    }

    private var firstLine: Binding<YouTubePlayerBarDetailField> {
        Binding(
            get: { self.lines.first },
            set: { field in
                var lines = self.lines
                lines.first = field
                self.settings.youtubePlayerBarDetails.setLines(lines, for: self.item)
            }
        )
    }

    private var secondLine: Binding<YouTubePlayerBarDetailField?> {
        Binding(
            get: { self.lines.second },
            set: { field in
                var lines = self.lines
                lines.second = field
                self.settings.youtubePlayerBarDetails.setLines(lines, for: self.item)
            }
        )
    }
}

// MARK: - YouTubeDetailLinesForm

/// The same pickers in a popover, for clicking a details block on the bar
/// preview. The real bar updates as they change.
struct YouTubeDetailLinesForm: View {
    let item: YouTubePlayerBarItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(self.item.title)
                .font(.headline)
            Form {
                YouTubeDetailLinePickers(item: self.item)
            }
            .formStyle(.columns)
        }
        .padding(16)
        .frame(width: 280)
    }
}

// MARK: - YouTubePlayerBarItemOptions

/// The settings of the YouTube bar's items that have any, in plain sight
/// under the bar preview: which two lines each details block on the bar
/// shows. (Clicking a details block on the preview opens the same pickers.)
struct YouTubePlayerBarItemOptions: View {
    @Bindable private var settings = SettingsManager.shared

    private static let configurable: [YouTubePlayerBarItem] = [.videoInfo, .channelInfo]

    var body: some View {
        let items = Self.configurable.filter { self.settings.youtubePlayerBar.contains($0) }
        VStack(alignment: .leading, spacing: 8) {
            Text("Item Options", comment: "Player bar customization section with the settings of the items on the bar")
                .font(.headline)
            if items.isEmpty {
                Text(
                    "Add Details or Avatar and Details to the bar to choose what their two lines show.",
                    comment: "Player bar customization hint when no item on the bar has settings"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            } else {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 16) {
                        Label(item.title, systemImage: item.systemImage)
                            .frame(width: 180, alignment: .leading)
                        YouTubeDetailLinePickers(item: item)
                            .fixedSize()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - YouTubeWatchPageCustomizationEditor

/// The Watch Page tab of YouTube's customization sheet: which parts of the
/// page show, and whether the page leaves out what the player bar shows.
struct YouTubeWatchPageCustomizationEditor: View {
    @Bindable private var settings = SettingsManager.shared

    var body: some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Below the Video", comment: "Watch page customization section")
                    .font(.headline)
                ForEach(YouTubeWatchPageElement.belowVideo) { element in
                    self.toggle(for: element)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Beside the Video", comment: "Watch page customization section")
                    .font(.headline)
                self.toggle(for: .liveChat)
                self.toggle(for: .lyrics)
                self.toggle(for: .related)

                Divider()
                    .padding(.vertical, 6)

                Toggle(isOn: self.$settings.youtubeWatchPage.hidesPlayerBarItems) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide What the Player Bar Shows", comment: "Watch page customization option")
                        Text(
                            "For example, the Subscribe button leaves the page once it's on the player bar.",
                            comment: "Explains the watch page option that hides what the player bar shows"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Toggle(isOn: self.$settings.youtubeWatchPage.hidesToolbarItems) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hide What the Toolbar Shows", comment: "Watch page customization option")
                        Text(
                            "For example, the video's title leaves the page once its details are in the toolbar.",
                            comment: "Explains the watch page option that hides what the window toolbar shows"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: 380, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private func toggle(for element: YouTubeWatchPageElement) -> some View {
        Toggle(isOn: self.isShown(element)) {
            HStack(spacing: 6) {
                Text(element.title)
                if self.isOnPlayerBar(element) {
                    Text("On the player bar", comment: "Marks a watch page element the player bar shows instead")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if self.isInToolbar(element) {
                    Text("In the toolbar", comment: "Marks a watch page element the window toolbar shows instead")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Whether the page leaves `element` out because the player bar shows it.
    private func isOnPlayerBar(_ element: YouTubeWatchPageElement) -> Bool {
        self.settings.youtubeWatchPage.hidesPlayerBarItems
            && YouTubeWatchPageLayout.playerBarShows(
                element,
                playerBar: self.settings.youtubePlayerBar,
                details: self.settings.youtubePlayerBarDetails
            )
    }

    /// Whether the page leaves `element` out because the toolbar shows it.
    private func isInToolbar(_ element: YouTubeWatchPageElement) -> Bool {
        self.settings.youtubeWatchPage.hidesToolbarItems
            && YouTubeWatchPageLayout.toolbarShows(
                element,
                playerBar: self.settings.youtubePlayerBar,
                details: self.settings.youtubePlayerBarDetails
            )
    }

    private func isShown(_ element: YouTubeWatchPageElement) -> Binding<Bool> {
        Binding(
            get: { !self.settings.youtubeWatchPage.hiddenElements.contains(element) },
            set: { isShown in
                if isShown {
                    self.settings.youtubeWatchPage.hiddenElements.remove(element)
                } else {
                    self.settings.youtubeWatchPage.hiddenElements.insert(element)
                }
            }
        )
    }
}
