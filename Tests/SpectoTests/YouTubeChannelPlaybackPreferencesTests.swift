import Foundation
import Testing
@testable import Specto

// MARK: - YouTubeChannelTrackMatcherTests

@Suite("YouTube channel track matcher", .tags(.service))
struct YouTubeChannelTrackMatcherTests {
    private static let original = YouTubeAudioTrack(
        id: "en-US.4", displayName: "English (US) original", isOriginal: true, isAutoDubbed: false
    )
    private static let spanishAuto = YouTubeAudioTrack(
        id: "es.10", displayName: "Spanish (auto-dubbed)", isOriginal: false, isAutoDubbed: true
    )
    private static let spanishHuman = YouTubeAudioTrack(
        id: "es-419.3", displayName: "Spanish (Latin America)", isOriginal: false, isAutoDubbed: false
    )

    @Test("Base languages drop the region, track number and auto-caption prefix", arguments: [
        ("en-US.4", "en"), ("es-419.3", "es"), (".en", "en"), ("a.en", "en"), ("pt_BR", "pt"), ("DE", "de"),
    ])
    func baseLanguage(code: String, expected: String) {
        #expect(YouTubeChannelTrackMatcher.baseLanguage(of: code) == expected)
    }

    @Test("Auto keeps YouTube's audio track")
    func automaticAudioKeepsTrack() {
        let tracks = [Self.original, Self.spanishAuto]
        #expect(YouTubeChannelTrackMatcher.audioTrackID(for: .automatic, in: tracks) == nil)
    }

    @Test("Original picks the track the player marks as the default")
    func originalPicksDefaultTrack() {
        let tracks = [Self.spanishAuto, Self.original]
        #expect(YouTubeChannelTrackMatcher.audioTrackID(for: .original, in: tracks) == "en-US.4")
    }

    @Test("A language prefers a human dub over an automatic one")
    func languagePrefersHumanDub() {
        let tracks = [Self.original, Self.spanishAuto, Self.spanishHuman]
        #expect(YouTubeChannelTrackMatcher.audioTrackID(for: .language("es"), in: tracks) == "es-419.3")
        #expect(YouTubeChannelTrackMatcher.audioTrackID(for: .language("es"), in: [Self.spanishAuto]) == "es.10")
    }

    @Test("A language the video has no dub in keeps YouTube's track")
    func missingLanguageKeepsTrack() {
        #expect(YouTubeChannelTrackMatcher.audioTrackID(for: .language("fr"), in: [Self.original]) == nil)
    }

    @Test("Captions: Auto leaves them, Off turns them off")
    func captionsAutoAndOff() {
        let tracks = [YouTubeCaptionTrack(languageCode: ".en", displayName: "English")]
        #expect(YouTubeChannelTrackMatcher.captionAction(for: .automatic, in: tracks) == .leave)
        #expect(YouTubeChannelTrackMatcher.captionAction(for: .off, in: tracks) == .turnOff)
    }

    @Test("Caption languages prefer written captions over automatic ones")
    func captionLanguagePrefersWrittenTrack() {
        let tracks = [
            YouTubeCaptionTrack(languageCode: "a.en", displayName: "English (auto-generated)"),
            YouTubeCaptionTrack(languageCode: ".en", displayName: "English"),
            YouTubeCaptionTrack(languageCode: ".de", displayName: "German"),
        ]
        #expect(YouTubeChannelTrackMatcher.captionAction(for: .language("en"), in: tracks) == .select(".en"))
        #expect(YouTubeChannelTrackMatcher.captionAction(for: .language("de"), in: tracks) == .select(".de"))
        #expect(
            YouTubeChannelTrackMatcher.captionAction(for: .language("en"), in: [tracks[0]]) == .select("a.en")
        )
        #expect(YouTubeChannelTrackMatcher.captionAction(for: .language("fr"), in: tracks) == .leave)
    }
}

// MARK: - YouTubeChannelPlaybackStoreTests

@Suite("YouTube channel playback store", .serialized, .tags(.service))
@MainActor
struct YouTubeChannelPlaybackStoreTests {
    private let defaults: UserDefaults
    private let suiteName = "YouTubeChannelPlaybackStoreTests.\(UUID().uuidString)"

    init() throws {
        self.defaults = try #require(UserDefaults(suiteName: self.suiteName))
    }

    @Test("Choices persist per channel")
    func choicesPersist() {
        let store = YouTubeChannelPlaybackStore(defaults: self.defaults)
        store.setAudio(.original, for: "UCa")
        store.setCaptions(.language("en"), for: "UCb")

        let reloaded = YouTubeChannelPlaybackStore(defaults: self.defaults)
        #expect(reloaded.preferences(for: "UCa") == YouTubeChannelPlaybackPreferences(audio: .original))
        #expect(reloaded.preferences(for: "UCb") == YouTubeChannelPlaybackPreferences(captions: .language("en")))
        #expect(reloaded.preferences(for: "UCc").isAutomatic)
        self.defaults.removePersistentDomain(forName: self.suiteName)
    }

    @Test("A channel back at Auto for both isn't stored")
    func automaticChannelIsRemoved() {
        let store = YouTubeChannelPlaybackStore(defaults: self.defaults)
        store.setCaptions(.off, for: "UCa")
        store.setCaptions(.automatic, for: "UCa")

        #expect(store.preferencesByChannel.isEmpty)
        self.defaults.removePersistentDomain(forName: self.suiteName)
    }
}

// MARK: - YouTubeChannelPlaybackApplyTests

/// The player applies a channel's choices once per video, after its tracks load.
@Suite("YouTube channel playback preferences in the player", .serialized, .tags(.service))
@MainActor
struct YouTubeChannelPlaybackApplyTests {
    private let controller = MockYouTubeWatchPlaybackController()
    private let sut: YouTubePlayerService

    init() {
        self.sut = YouTubePlayerService(
            playbackController: self.controller,
            leaveVideoBehavior: { .popOutToWindow }
        )
        self.controller.audioTracks = [
            YouTubeAudioTrack(id: "en-US.4", displayName: "English original", isOriginal: true, isAutoDubbed: false),
            YouTubeAudioTrack(id: "es.10", displayName: "Spanish", isOriginal: false, isAutoDubbed: true),
        ]
        self.controller.captionTracks = [
            YouTubeCaptionTrack(languageCode: "a.en", displayName: "English (auto-generated)"),
            YouTubeCaptionTrack(languageCode: ".de", displayName: "German"),
        ]
    }

    /// Saves `preferences` for `channelId` in a store of the test's own.
    private func use(_ preferences: YouTubeChannelPlaybackPreferences, for channelId: String = "UCtest") {
        let suiteName = "YouTubeChannelPlaybackApplyTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        let store = YouTubeChannelPlaybackStore(defaults: defaults)
        store.setAudio(preferences.audio, for: channelId)
        store.setCaptions(preferences.captions, for: channelId)
        // The store keeps what it saved in memory; the file can go.
        defaults.removePersistentDomain(forName: suiteName)
        self.sut.channelPlaybackStore = store
    }

    @Test("The channel's dub replaces YouTube's track, without a second switch")
    func audioPreferenceApplies() async {
        self.use(YouTubeChannelPlaybackPreferences(audio: .original))
        self.controller.activeAudioTrackID = "es.10"
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        await self.sut.refreshAudioAndSpeedOptions()
        #expect(self.sut.activeAudioTrackID == "en-US.4")
        #expect(self.controller.selectedAudioTrackIDs == ["en-US.4"])

        // The user's own pick afterwards stands.
        self.sut.selectAudioTrack(id: "es.10")
        await self.sut.refreshAudioAndSpeedOptions()
        #expect(self.controller.selectedAudioTrackIDs == ["en-US.4", "es.10"])
    }

    @Test("A channel at Auto leaves the audio track")
    func automaticAudioLeavesTrack() async {
        self.use(YouTubeChannelPlaybackPreferences())
        self.controller.activeAudioTrackID = "es.10"
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        await self.sut.refreshAudioAndSpeedOptions()
        #expect(self.controller.selectedAudioTrackIDs.isEmpty)
    }

    @Test("Each new video gets the channel's choice again")
    func choiceAppliesPerVideo() async {
        self.use(YouTubeChannelPlaybackPreferences(audio: .language("es")))
        self.controller.activeAudioTrackID = "en-US.4"
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        await self.sut.refreshAudioAndSpeedOptions()

        self.controller.activeAudioTrackID = "en-US.4"
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "def"))
        await self.sut.refreshAudioAndSpeedOptions()

        #expect(self.controller.selectedAudioTrackIDs == ["es.10", "es.10"])
    }

    @Test("Captions turn off for a channel set to Off")
    func captionsTurnOff() async {
        self.use(YouTubeChannelPlaybackPreferences(captions: .off))
        self.controller.activeCaption = "a.en"
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        await self.sut.refreshPlaybackOptions()
        #expect(self.sut.activeCaptionLanguageCode == nil)
        #expect(self.controller.selectedCaption == .some(nil))
    }

    @Test("Captions switch to the channel's language")
    func captionsSelectLanguage() async {
        self.use(YouTubeChannelPlaybackPreferences(captions: .language("de")))
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        await self.sut.refreshPlaybackOptions()
        #expect(self.sut.activeCaptionLanguageCode == ".de")
        #expect(self.controller.selectedCaption == .some(".de"))
    }

    @Test("A preroll ad doesn't use up the channel's captions choice")
    func captionsWaitOutPrerollAd() async {
        self.use(YouTubeChannelPlaybackPreferences(captions: .language("de")))
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        self.sut.updatePlaybackState(.init(isPlaying: true, progress: 2, duration: 15, videoId: "abc", isAd: true))

        await self.sut.refreshPlaybackOptions()
        #expect(self.controller.selectedCaption == nil)

        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 1,
            duration: 600,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))
        #expect(self.controller.selectedCaption == .some(".de"))
    }

    @Test("Captions already off stay untouched for a channel set to Off")
    func captionsAlreadyOff() async {
        self.use(YouTubeChannelPlaybackPreferences(captions: .off))
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        await self.sut.refreshPlaybackOptions()
        #expect(self.controller.selectedCaption == nil)
    }

    @Test("A channel known only from the watch page applies when its details arrive")
    func channelFromDetailsApplies() async {
        self.use(YouTubeChannelPlaybackPreferences(audio: .original), for: "UCpage")
        self.controller.activeAudioTrackID = "es.10"
        self.sut.play(video: YouTubeVideo(
            videoId: "abc",
            title: "Linked video",
            channelName: nil,
            channelId: nil,
            lengthText: nil,
            viewCountText: nil,
            publishedText: nil,
            thumbnailURL: nil,
            isLive: false,
            isShort: false,
            watchedPercent: nil
        ))
        await self.sut.refreshAudioAndSpeedOptions()
        #expect(self.controller.selectedAudioTrackIDs.isEmpty)

        self.sut.setCurrentDetails(YouTubeWatchDetails(
            channel: YouTubeChannel(
                channelId: "UCpage",
                name: "Page Channel",
                handle: nil,
                subscriberCountText: nil,
                descriptionSnippet: nil,
                thumbnailURL: nil
            ),
            viewCountText: nil,
            publishedText: nil
        ))
        #expect(self.controller.selectedAudioTrackIDs == ["en-US.4"])
    }
}
