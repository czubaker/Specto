import SwiftUI

// MARK: - YouTubeChannelPlaybackPickers

/// A channel's audio and caption choices, as two submenus: Auto, Original or
/// a dub language; Auto, Off or a caption language. Every video of the
/// channel starts with them (ADR-0061).
struct YouTubeChannelPlaybackPickers: View {
    let channelId: String

    @State private var store = YouTubeChannelPlaybackStore.shared

    /// Languages YouTube commonly dubs and captions into, offered even before
    /// a video of the channel shows which it has.
    static let commonLanguages = [
        "en", "es", "pt", "fr", "de", "it", "nl", "sv", "pl", "cs", "uk", "be",
        "tr", "ar", "hi", "id", "ja", "ko", "zh",
    ]

    var body: some View {
        let preferences = self.store.preferences(for: self.channelId)

        Picker(String(localized: "Audio track"), selection: self.audioSelection) {
            Text("Auto", comment: "Channel audio track choice: whatever YouTube picks")
                .tag(YouTubeChannelPlaybackPreferences.Audio.automatic)
            Text("Original", comment: "Channel audio track choice: the video's original audio, never a dub")
                .tag(YouTubeChannelPlaybackPreferences.Audio.original)
            Divider()
            ForEach(Self.languages(including: preferences.audio.language), id: \.self) { language in
                Text(Self.displayName(for: language))
                    .tag(YouTubeChannelPlaybackPreferences.Audio.language(language))
            }
        }
        .pickerStyle(.menu)

        Picker(String(localized: "Closed captions"), selection: self.captionsSelection) {
            Text("Auto", comment: "Channel captions choice: whatever YouTube picks")
                .tag(YouTubeChannelPlaybackPreferences.Captions.automatic)
            Text("Off", comment: "Captions off menu item")
                .tag(YouTubeChannelPlaybackPreferences.Captions.off)
            Divider()
            ForEach(Self.languages(including: preferences.captions.language), id: \.self) { language in
                Text(Self.displayName(for: language))
                    .tag(YouTubeChannelPlaybackPreferences.Captions.language(language))
            }
        }
        .pickerStyle(.menu)
    }

    private var audioSelection: Binding<YouTubeChannelPlaybackPreferences.Audio> {
        Binding(
            get: { self.store.preferences(for: self.channelId).audio },
            set: { self.store.setAudio($0, for: self.channelId) }
        )
    }

    private var captionsSelection: Binding<YouTubeChannelPlaybackPreferences.Captions> {
        Binding(
            get: { self.store.preferences(for: self.channelId).captions },
            set: { self.store.setCaptions($0, for: self.channelId) }
        )
    }

    /// The common languages, sorted by name, plus a saved one that isn't
    /// among them (picked from a video's own tracks), so the picker can show it.
    static func languages(including saved: String?) -> [String] {
        var languages = self.commonLanguages
        if let saved, !languages.contains(saved) {
            languages.append(saved)
        }
        return languages.sorted {
            self.displayName(for: $0).localizedStandardCompare(self.displayName(for: $1)) == .orderedAscending
        }
    }

    /// A language's name in the app's language: "Spanish" for "es".
    static func displayName(for language: String) -> String {
        let locale = Locale(identifier: AppLocalization.overrideLanguageCode ?? Locale.preferredLanguages.first ?? "en")
        let name = locale.localizedString(forLanguageCode: language) ?? language
        return name.prefix(1).capitalized(with: locale) + name.dropFirst()
    }
}

// MARK: - YouTubeChannelPlaybackMenu

/// The channel header's globe button: the channel's audio and caption choices.
struct YouTubeChannelPlaybackMenu: View {
    let channelId: String

    @State private var store = YouTubeChannelPlaybackStore.shared

    var body: some View {
        let isCustomized = !self.store.preferences(for: self.channelId).isAutomatic
        Menu {
            YouTubeChannelPlaybackPickers(channelId: self.channelId)
        } label: {
            Image(systemName: "globe")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(
                    isCustomized ? AnyShapeStyle(PackageResourceLookup.brandAccent) : AnyShapeStyle(.primary)
                )
                .frame(width: 36, height: 36)
                .compatGlass(interactive: true, in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Audio and Captions"))
        .accessibilityLabel(String(localized: "Audio and Captions"))
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.channelPlaybackMenu)
    }
}

// MARK: - YouTubeChannelPlaybackToggle

/// "Use for This Channel" under the player bar's audio and caption pickers:
/// keeps the current track's language, or captions off, for every video of
/// the playing video's channel.
struct YouTubeChannelPlaybackToggle: View {
    enum Kind {
        case audio
        case captions
    }

    let kind: Kind

    @Environment(YouTubePlayerService.self) private var player
    @State private var store = YouTubeChannelPlaybackStore.shared

    var body: some View {
        if let channelId = self.player.currentChannelId {
            Toggle(String(localized: "Use for This Channel"), isOn: self.isOn(channelId: channelId))
        }
    }

    private func isOn(channelId: String) -> Binding<Bool> {
        Binding(
            get: {
                let preferences = self.store.preferences(for: channelId)
                switch self.kind {
                case .audio:
                    return preferences.audio != .automatic && preferences.audio == self.currentAudio
                case .captions:
                    return preferences.captions != .automatic && preferences.captions == self.currentCaptions
                }
            },
            set: { isOn in
                switch self.kind {
                case .audio:
                    self.store.setAudio(isOn ? self.currentAudio : .automatic, for: channelId)
                case .captions:
                    self.store.setCaptions(isOn ? self.currentCaptions : .automatic, for: channelId)
                }
            }
        )
    }

    /// The playing audio track as a channel choice: Original, or its language.
    private var currentAudio: YouTubeChannelPlaybackPreferences.Audio {
        guard let id = self.player.activeAudioTrackID,
              let track = self.player.audioTracks.first(where: { $0.id == id })
        else { return .automatic }
        if track.isOriginal {
            return .original
        }
        return .language(YouTubeChannelTrackMatcher.baseLanguage(of: track.id))
    }

    /// The captions on screen as a channel choice: Off, or their language.
    private var currentCaptions: YouTubeChannelPlaybackPreferences.Captions {
        guard let code = self.player.activeCaptionLanguageCode else { return .off }
        return .language(YouTubeChannelTrackMatcher.baseLanguage(of: code))
    }
}

// MARK: - Saved Language

extension YouTubeChannelPlaybackPreferences.Audio {
    /// The dub language this choice asks for, if any.
    var language: String? {
        if case let .language(language) = self {
            return language
        }
        return nil
    }
}

extension YouTubeChannelPlaybackPreferences.Captions {
    /// The caption language this choice asks for, if any.
    var language: String? {
        if case let .language(language) = self {
            return language
        }
        return nil
    }
}

extension AccessibilityID.YouTubeContent {
    static let channelPlaybackMenu = "youtubeContent.channelPlaybackMenu"
}
