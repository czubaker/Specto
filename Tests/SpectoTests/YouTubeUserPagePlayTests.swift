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
    func userPagePlayAfterNativePauseResumes() async throws {
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        self.sut.updatePlaybackState(.init(isPlaying: true, progress: 10, duration: 60, videoId: "abc"))
        self.sut.pause()
        self.sut.updatePlaybackState(.init(isPlaying: false, progress: 10, duration: 60, videoId: "abc"))
        let pausesAfterCommand = self.controller.pauseCount

        // A click on the video, after the pause.
        try await Task.sleep(for: .milliseconds(5))
        let inputAt = Date().timeIntervalSince1970 * 1000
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

    @Test("A play the page reports while Specto's pause is pending, or with input from the future, stays paused")
    func pendingPauseOrFutureInputStaysPaused() async throws {
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        self.sut.updatePlaybackState(.init(isPlaying: true, progress: 10, duration: 60, videoId: "abc"))
        self.sut.pause()
        try await Task.sleep(for: .milliseconds(5))
        let pausesAfterCommand = self.controller.pauseCount

        // The page hasn't paused yet.
        var pending = YouTubePlayerService.PlaybackUpdate(isPlaying: true, progress: 10, duration: 60, videoId: "abc")
        pending.nativePausePending = true
        pending.userPlayInputAtMilliseconds = Date().timeIntervalSince1970 * 1000
        self.sut.updatePlaybackState(pending)
        #expect(!self.sut.isPlaying)

        // Input stamped later than now isn't real.
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 10,
            duration: 60,
            videoId: "abc",
            userPlayInputAtMilliseconds: Date().timeIntervalSince1970 * 1000 + 60000
        ))
        #expect(!self.sut.isPlaying)
        #expect(self.controller.pauseCount > pausesAfterCommand)
    }
}
