import SwiftUI

// MARK: - YouTubeSettingsView

/// Settings for the regular YouTube video experience (distinct from the Music
/// experience): playback, the video player, the video window, the watch page,
/// and the layout of the tabs and player bar.
struct YouTubeSettingsView: View {
    @State private var settings = SettingsManager.shared
    /// Home's parts: read here so the rows follow a change.
    @State private var homeSettings = MacHomeSettings.shared

    var body: some View {
        Form {
            Section {
                Toggle(String(localized: "Autoplay"), isOn: self.$settings.youtubeAutoplayEnabled)
                    .help(String(localized: "When a video ends, count down and play the next related video."))
            } header: {
                Text(String(localized: "Playback"))
            } footer: {
                Text(String(localized: "Videos you queue with Play Next or Add to Queue play first, with or without Autoplay."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            self.sponsorBlockSection

            self.homeSection

            Section {
                Toggle(String(localized: "Lighter Video Player (Experimental)"), isOn: self.$settings.youtubeLighterPlayerEnabled)
                    .help(String(localized: "Takes effect with the next video you open."))
            } footer: {
                Text(String(localized: "Uses YouTube’s embedded player, which needs less memory and starts faster. Some videos fall back to the full YouTube page."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(String(localized: "Float on Top"), isOn: self.$settings.keepYouTubeVideoOnTop)
                    .help(String(localized: "Keep the video above standard windows on this Space."))

                Picker(String(localized: "When You Leave a Playing Video"), selection: self.$settings.youtubeLeaveVideoBehavior) {
                    ForEach(YouTubeLeaveVideoBehavior.allCases) { behavior in
                        Text(behavior.displayName).tag(behavior)
                    }
                }
                .help(String(localized: "Choose what a playing video does when you leave its page: shrink into the player bar, pop out to a floating window, or stop."))
            } header: {
                Text(String(localized: "Video Window"))
            } footer: {
                Text(String(localized: "In the player bar, click the video to go back to it. A paused video stops when you leave its page. The pop-out and full-view buttons work with any choice."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(String(localized: "Show Controls on Video"), isOn: self.$settings.showYouTubeControlsOnVideo)
                    .help(String(localized: "Controls appear when you move the pointer over the video and fade out while it plays."))

                Toggle(String(localized: "Find Lyrics Automatically"), isOn: self.$settings.youtubeLyricsAutoFind)
                    .help(String(localized: "Look up lyrics on LRCLib for every video you open."))

                Button(String(localized: "Customize Watch Page…")) {
                    PlayerBarCustomization.shared.presentWatchPage()
                }
            } header: {
                Text(String(localized: "Watch Page"))
            } footer: {
                Text(String(localized: "Lyrics come from LRCLib, a public lyrics site, which gets each video’s title when Specto looks its song up."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(String(localized: "Ambient Color Backdrop"), isOn: self.$settings.ambientBackdropEnabled)
                    .help(String(localized: "Show a soft color glow, drawn from the video, behind the player"))

                if self.settings.ambientBackdropEnabled {
                    Picker(String(localized: "Style"), selection: self.$settings.ambientBackdropStyle) {
                        ForEach(AmbientBackdropStyle.userSelectableCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .help(String(localized: "\"Live\" shifts the colors as the video plays; the others stay constant"))
                }
            } header: {
                Text(String(localized: "Ambient Backdrop"))
            } footer: {
                Text(String(localized: "A soft color glow drawn from the video plays behind the player. Applies to YouTube videos, not Music."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(String(localized: "Dark Mode"), selection: self.$settings.youtubeDarkTheme) {
                    ForEach(YouTubeDarkTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
            } header: {
                Text(String(localized: "Appearance"))
            } footer: {
                Text(String(localized: "True Black makes dark mode pure black, which suits OLED displays. Applies to YouTube, not Music."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button(String(localized: "Customize Tabs…")) {
                    PlayerBarCustomization.shared.present(for: .video, page: .tabs)
                }
                Button(String(localized: "Customize Player Bar…")) {
                    PlayerBarCustomization.shared.present(for: .video)
                }
            } header: {
                Text(String(localized: "Tabs and Player Bar"))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Home

private extension YouTubeSettingsView {
    /// Home's parts, top to bottom: each shown or left out, moved with its
    /// arrows, and the categories as buttons or as rows (`HomePart`, ADR-0081).
    var homeSection: some View {
        Section {
            let parts = self.settings.homeParts
            ForEach(parts) { part in
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { self.settings.showsHomePart(part) },
                        set: { self.settings.setShowsHomePart(part, $0) }
                    )) {
                        Label(part.title, systemImage: part.systemImage)
                    }
                    // The last part on screen stays on: Home is never empty.
                    .disabled(self.settings.shownHomeParts == [part])

                    self.moveButton(part, by: -1, in: parts)
                    self.moveButton(part, by: 1, in: parts)
                }
            }

            Toggle(String(localized: "Categories as Buttons"), isOn: self.$homeSettings.categoriesAsButtons)
        } header: {
            Text(String(localized: "Home"))
        } footer: {
            Text(String(
                localized: "Use the arrows to change the order, and turn a part off to leave it out of Home. As buttons, the categories sit right above the recommendations, and a click shows that category’s videos. Otherwise each category is a row of videos."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    func moveButton(_ part: HomePart, by offset: Int, in parts: [HomePart]) -> some View {
        let index = parts.firstIndex(of: part) ?? 0
        let destination = index + offset
        let title = offset < 0 ? String(localized: "Move Up") : String(localized: "Move Down")
        return Button {
            var moved = parts
            moved.swapAt(index, destination)
            self.settings.homeParts = moved
        } label: {
            Image(systemName: offset < 0 ? "chevron.up" : "chevron.down")
        }
        .buttonStyle(.borderless)
        .disabled(!parts.indices.contains(destination))
        .help(title)
        .accessibilityLabel(Text(verbatim: "\(title): \(part.title)"))
    }
}

// MARK: - SponsorBlock

extension YouTubeSettingsView {
    /// Which parts of a video SponsorBlock's community marked are skipped (ADR-0083): the switch,
    /// and under it one switch per kind, in SponsorBlock's own colors, as in the iPhone app.
    var sponsorBlockSection: some View {
        Section {
            // The kinds come in under the switch and leave the same way, not at once.
            Toggle(isOn: self.$settings.sponsorBlockEnabled.animation(.smooth(duration: 0.3))) {
                Text(verbatim: "SponsorBlock")
            }
            if self.settings.sponsorBlockEnabled {
                ForEach(SponsorBlockSegment.Category.allCases, id: \.self) { category in
                    Toggle(isOn: self.sponsorBlockBinding(for: category)) {
                        Label {
                            Text(category.title)
                        } icon: {
                            Circle()
                                .fill(category.color)
                                .frame(width: 10, height: 10)
                        }
                    }
                }
            }
        } header: {
            Text(String(localized: "Skipped Parts of Videos"))
        } footer: {
            Text(String(localized: "The parts are marked by SponsorBlock's community. Specto asks for them in a way that doesn't tell SponsorBlock which video you are watching."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func sponsorBlockBinding(for category: SponsorBlockSegment.Category) -> Binding<Bool> {
        Binding(
            get: { self.settings.sponsorBlockCategories.contains(category) },
            set: { isOn in
                if isOn {
                    self.settings.sponsorBlockCategories.insert(category)
                } else {
                    self.settings.sponsorBlockCategories.remove(category)
                }
            }
        )
    }
}
