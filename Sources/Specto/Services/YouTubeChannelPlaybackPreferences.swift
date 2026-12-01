import Foundation
import Observation

// MARK: - YouTubeChannelPlaybackPreferences

/// Audio and caption choices that apply to every video of one channel: a
/// channel the user always watches dubbed, or always with captions in a
/// language, or never with captions.
struct YouTubeChannelPlaybackPreferences: Codable, Equatable, Sendable {
    enum Audio: Codable, Equatable, Hashable, Sendable {
        /// Whatever YouTube picks.
        case automatic
        /// The video's original audio, never a dub.
        case original
        /// A dub in this language (a base code such as "es"), when the video has one.
        case language(String)
    }

    enum Captions: Codable, Equatable, Hashable, Sendable {
        /// Whatever YouTube picks, including a saved "always show captions".
        case automatic
        case off
        /// Captions in this language (a base code such as "en"), when the video has them.
        case language(String)
    }

    var audio: Audio = .automatic
    var captions: Captions = .automatic

    var isAutomatic: Bool {
        self.audio == .automatic && self.captions == .automatic
    }
}

// MARK: - YouTubeChannelPlaybackStore

/// Each channel's playback preferences, saved in UserDefaults. Channels left
/// at Auto for both aren't stored.
@MainActor
@Observable
final class YouTubeChannelPlaybackStore {
    static let shared = YouTubeChannelPlaybackStore()

    private static let defaultsKey = "youtube.channelPlaybackPreferences"

    private(set) var preferencesByChannel: [String: YouTubeChannelPlaybackPreferences]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([String: YouTubeChannelPlaybackPreferences].self, from: data)
        {
            self.preferencesByChannel = decoded
        } else {
            self.preferencesByChannel = [:]
        }
    }

    func preferences(for channelId: String) -> YouTubeChannelPlaybackPreferences {
        self.preferencesByChannel[channelId] ?? YouTubeChannelPlaybackPreferences()
    }

    func setAudio(_ audio: YouTubeChannelPlaybackPreferences.Audio, for channelId: String) {
        var preferences = self.preferences(for: channelId)
        preferences.audio = audio
        self.store(preferences, for: channelId)
    }

    func setCaptions(_ captions: YouTubeChannelPlaybackPreferences.Captions, for channelId: String) {
        var preferences = self.preferences(for: channelId)
        preferences.captions = captions
        self.store(preferences, for: channelId)
    }

    private func store(_ preferences: YouTubeChannelPlaybackPreferences, for channelId: String) {
        self.preferencesByChannel[channelId] = preferences.isAutomatic ? nil : preferences
        if let data = try? JSONEncoder().encode(self.preferencesByChannel) {
            self.defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - YouTubeChannelTrackMatcher

/// Picks the audio and caption tracks a channel's preferences ask for, among
/// the ones the player offers for a video.
enum YouTubeChannelTrackMatcher {
    enum CaptionAction: Equatable {
        /// Leave captions as YouTube set them.
        case leave
        case turnOff
        case select(String)
    }

    /// The base language of a track code: "en" for "en-US.4" (an audio track),
    /// ".en", "a.en" (an auto-generated caption track) or "en_GB".
    static func baseLanguage(of code: String) -> String {
        var trimmed = Substring(code)
        if trimmed.hasPrefix("a.") {
            trimmed = trimmed.dropFirst(2)
        } else if trimmed.hasPrefix(".") {
            trimmed = trimmed.dropFirst()
        }
        let language = trimmed.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" }).first ?? ""
        return language.lowercased()
    }

    /// The audio track to switch to, or nil to keep the current one: none is
    /// asked for, or the video has no track in the language. A human dub
    /// wins over an automatic one.
    static func audioTrackID(
        for audio: YouTubeChannelPlaybackPreferences.Audio,
        in tracks: [YouTubeAudioTrack]
    ) -> String? {
        switch audio {
        case .automatic:
            return nil
        case .original:
            return tracks.first(where: \.isOriginal)?.id
        case let .language(language):
            let matching = tracks.filter { self.baseLanguage(of: $0.id) == language }
            return (matching.first(where: { !$0.isAutoDubbed }) ?? matching.first)?.id
        }
    }

    /// What to do with captions. A language the video has no captions in is
    /// left to YouTube; captions someone wrote win over automatic ones.
    static func captionAction(
        for captions: YouTubeChannelPlaybackPreferences.Captions,
        in tracks: [YouTubeCaptionTrack]
    ) -> CaptionAction {
        switch captions {
        case .automatic:
            return .leave
        case .off:
            return .turnOff
        case let .language(language):
            let matching = tracks.filter { self.baseLanguage(of: $0.languageCode) == language }
            let written = matching.first { !$0.languageCode.hasPrefix("a.") }
            guard let track = written ?? matching.first else { return .leave }
            return .select(track.languageCode)
        }
    }
}
