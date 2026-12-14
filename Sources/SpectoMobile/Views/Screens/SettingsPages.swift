import SwiftUI

// MARK: - YouTubeSettingsScreen

/// The settings of the app's YouTube part: how videos play, which parts of them are skipped,
/// and what its tab bar holds.
struct YouTubeSettingsScreen: View {
    @State private var settings = SettingsManager.shared

    var body: some View {
        @Bindable var settings = self.settings

        Form {
            Section {
                Toggle(String(localized: "Autoplay"), isOn: $settings.youtubeAutoplayEnabled)
                Toggle(String(localized: "Specto's Own Player"), isOn: $settings.usesOwnPlayer)
                Toggle(String(localized: "Automatic Picture in Picture"), isOn: $settings.automaticPictureInPicture)
                    .disabled(!settings.usesOwnPlayer)
            } header: {
                Text(String(localized: "Playback"))
            } footer: {
                Text(String(
                    localized: "YouTube offers some videos as a plain stream. Specto plays those in the system's own player: no ads, and Picture in Picture starts by itself when you leave the app. All other videos play in YouTube's player."
                ))
            }
            .onChange(of: settings.automaticPictureInPicture) { _, isOn in
                NativeVideoPlayer.shared.startsPictureInPictureAutomatically = isOn
            }

            SponsorBlockSection()

            Section {
                NavigationLink(value: MobileRoute.homeLayout) {
                    Label(String(localized: "Home"), systemImage: "house")
                }
                Toggle(String(localized: "Hide Members-Only Videos"), isOn: $settings.hidesMembersOnlyVideos)
            } footer: {
                Text(String(
                    localized: "Videos that only a channel's paying members can watch are left out of Home, Subscriptions, Explore, search results and Up Next. Specto can't tell which channels you are a member of, so theirs are left out too."
                ))
            }

            DockSection()
        }
        .navigationTitle(String(localized: "YouTube"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - HomeLayoutScreen

/// What Home is made of: its parts in an order to drag, each with a switch, and whether
/// YouTube's categories are buttons or rows of videos.
struct HomeLayoutScreen: View {
    @State private var settings = SettingsManager.shared

    var body: some View {
        @Bindable var settings = self.settings

        List {
            Section {
                ForEach(settings.homeParts) { part in
                    Toggle(isOn: Binding(
                        get: { settings.showsHomePart(part) },
                        set: { settings.setShowsHomePart(part, $0) }
                    )) {
                        Label(part.title, systemImage: part.systemImage)
                    }
                    // The last part on screen stays on: Home is never empty.
                    .disabled(settings.shownHomeParts == [part])
                }
                .onMove { from, to in
                    var parts = settings.homeParts
                    parts.move(fromOffsets: from, toOffset: to)
                    settings.homeParts = parts
                }
            } footer: {
                Text(String(localized: "Drag to change the order. Turn a part off to leave it out of Home."))
            }

            Section {
                Toggle(String(localized: "Categories as Buttons"), isOn: $settings.homeCategoriesAsButtons)
            } footer: {
                Text(String(
                    localized: "The categories YouTube suggests become a row of buttons, and a tap shows that category's videos. Otherwise each category is a row of videos."
                ))
            }
        }
        // Always ready to drag: the handles are what says the order can change.
        .environment(\.editMode, .constant(.active))
        .navigationTitle(String(localized: "Home"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - MusicSettingsScreen

/// The settings of the app's YouTube Music part: where a song comes up, and what of it is
/// skipped.
///
/// Songs play in YouTube's player, so the own player and Picture in Picture are not here, and
/// YouTube Music's tabs are always the same three.
struct MusicSettingsScreen: View {
    @State private var settings = SettingsManager.shared

    var body: some View {
        @Bindable var settings = self.settings

        Form {
            Section {
                Toggle(String(localized: "Open the Player When a Song Starts"), isOn: $settings.musicOpensPlayer)
            } header: {
                Text(String(localized: "Playback"))
            } footer: {
                Text(String(localized: "Otherwise a song starts in the mini player, and you can go on browsing."))
            }

            Section {
                Toggle(String(localized: "Romanize Lyrics"), isOn: $settings.romanizationEnabled)
            } header: {
                Text(String(localized: "Lyrics"))
            } footer: {
                Text(String(localized: "Show romanized text (romaji, pinyin, etc.) below non-Latin lyrics"))
            }

            Section {
                Toggle(String(localized: "Skip Non-Music Parts"), isOn: $settings.musicSkipsNonMusicParts)
            } footer: {
                Text(String(
                    localized: "In a music video, the parts without music are skipped: talk before the song, a scene in the middle, the credits. The parts are marked by SponsorBlock's community."
                ))
            }
            .onChange(of: settings.musicSkipsNonMusicParts) { _, _ in
                SponsorBlockController.shared.reload()
            }
        }
        .navigationTitle(String(localized: "YouTube Music"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
