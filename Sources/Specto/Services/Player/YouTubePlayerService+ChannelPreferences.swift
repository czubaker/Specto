import Foundation

// MARK: - Channel Playback Preferences

extension YouTubePlayerService {
    /// The channel choices a video already got.
    struct AppliedChannelPreferences: OptionSet {
        let rawValue: Int

        static let audio = Self(rawValue: 1 << 0)
        static let captions = Self(rawValue: 1 << 1)
    }

    /// The channel of the current video: from its watch page, else its card.
    var currentChannelId: String? {
        if let channelId = self.currentChannel?.channelId, !channelId.isEmpty {
            return channelId
        }
        if let channelId = self.currentVideo?.channelId, !channelId.isEmpty {
            return channelId
        }
        return nil
    }

    /// Switches the current video to the audio track its channel's saved
    /// choice asks for, once per video and once its tracks and channel are
    /// known. A video without such a track keeps YouTube's.
    func applyChannelAudioPreferenceIfNeeded() {
        guard !self.appliedChannelPreferences.contains(.audio),
              !self.isShowingAd,
              !self.audioTracks.isEmpty,
              self.activeAudioTrackID != nil,
              let channelId = self.currentChannelId
        else { return }
        self.appliedChannelPreferences.insert(.audio)

        let audio = self.channelPlaybackStore.preferences(for: channelId).audio
        guard let trackID = YouTubeChannelTrackMatcher.audioTrackID(for: audio, in: self.audioTracks),
              trackID != self.activeAudioTrackID
        else { return }
        self.switchAudioTrack(to: trackID)
    }

    /// Turns captions off or picks the language the current video's channel
    /// asks for, once per video and once its caption tracks and channel are
    /// known, after any preroll ad.
    func applyChannelCaptionPreferenceIfNeeded() {
        guard !self.appliedChannelPreferences.contains(.captions),
              !self.isShowingAd,
              !self.captionTracks.isEmpty,
              let channelId = self.currentChannelId
        else { return }
        self.appliedChannelPreferences.insert(.captions)

        let captions = self.channelPlaybackStore.preferences(for: channelId).captions
        switch YouTubeChannelTrackMatcher.captionAction(for: captions, in: self.captionTracks) {
        case .leave:
            return
        case .turnOff:
            guard self.activeCaptionLanguageCode != nil else { return }
            self.switchCaptionTrack(to: nil)
        case let .select(code):
            guard code != self.activeCaptionLanguageCode else { return }
            self.switchCaptionTrack(to: code)
        }
    }
}
