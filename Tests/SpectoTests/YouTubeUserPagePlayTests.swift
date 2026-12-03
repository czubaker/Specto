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

    @Test("A play with input from the future stays paused")
    func futureInputStaysPaused() async throws {
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        self.sut.updatePlaybackState(.init(isPlaying: true, progress: 10, duration: 60, videoId: "abc"))
        self.sut.pause()
        try await Task.sleep(for: .milliseconds(5))
        let pausesAfterCommand = self.controller.pauseCount

        // The page reads Specto's clock, so input stamped later than now isn't real.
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

    @Test("A late play with input from before a reload hold stays paused")
    func inputBeforeReloadHoldStaysPaused() async throws {
        self.sut.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        // The user clicks the video, and the page plays.
        try await Task.sleep(for: .milliseconds(5))
        let inputAt = Date().timeIntervalSince1970 * 1000
        try await Task.sleep(for: .milliseconds(5))

        // A navigation is cancelled: Specto holds the video paused until the
        // user resumes, without a pause command of its own.
        self.sut.handleWebNavigationCancellation()

        // A late sample from the outgoing page, carrying that older click,
        // neither resumes nor runs the held reload.
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 10,
            duration: 60,
            videoId: "abc",
            userPlayInputAtMilliseconds: inputAt
        ))
        #expect(!self.sut.isPlaying)
        #expect(self.controller.reloadedVideoIds.isEmpty)
    }
}
