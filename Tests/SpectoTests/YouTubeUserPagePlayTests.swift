import Foundation
import Testing
@testable import Specto

/// A click on the video (or a key the page's player handles) after a pause
/// from Specto's controls plays the video, like the play button. Plays the
/// page starts on its own still yield to that pause.
@Suite("YouTube plays the user starts in the page", .serialized, .tags(.service))
@MainActor
struct YouTubeUserPagePlayTests {
    private let controller: MockYouTubeWatchPlaybackController
    private let sut: YouTubePlayerService

    init() {
        self.controller = MockYouTubeWatchPlaybackController()
        self.sut = YouTubePlayerService(playbackController: self.controller)
    }

    @Test("A play the user starts on the video after a pause from Specto plays")
    func userPagePlayAfterNativePauseResumes() {
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        self.sut.updatePlaybackState(.init(isPlaying: true, progress: 10, duration: 60, videoId: "abc"))
        self.sut.pause()
        self.sut.updatePlaybackState(.init(isPlaying: false, progress: 10, duration: 60, videoId: "abc"))
        let pausesAfterCommand = self.controller.pauseCount

        // A click on the video, after the pause.
        let inputAt = Date().timeIntervalSince1970 * 1000 + 1
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 10,
            duration: 60,
            videoId: "abc",
            userPlayInputAtMilliseconds: inputAt
        ))
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 11,
            duration: 60,
            videoId: "abc",
            userPlayInputAtMilliseconds: inputAt
        ))

        #expect(self.sut.isPlaying)
        #expect(self.controller.pauseCount == pausesAfterCommand)

        // Pausing from Specto again still holds against plays the page
        // starts on its own.
        self.sut.pause()
        self.sut.updatePlaybackState(.init(isPlaying: true, progress: 12, duration: 60, videoId: "abc"))
        #expect(!self.sut.isPlaying)
    }

    @Test("A play from user input before a pause from Specto stays paused")
    func userPagePlayBeforeNativePauseStaysPaused() {
        let inputAt = Date().timeIntervalSince1970 * 1000 - 1000
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 10,
            duration: 60,
            videoId: "abc",
            userPlayInputAtMilliseconds: inputAt
        ))
        self.sut.pause()
        let pausesAfterCommand = self.controller.pauseCount

        // A sample the page sent before it got the pause, or the page playing
        // again on the strength of the same click.
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 10,
            duration: 60,
            videoId: "abc",
            userPlayInputAtMilliseconds: inputAt
        ))

        #expect(!self.sut.isPlaying)
        #expect(self.controller.pauseCount == pausesAfterCommand + 1)
    }
}
