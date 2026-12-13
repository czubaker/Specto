import JavaScriptCore
import Testing
@testable import Specto

// MARK: - YouTubePageVideoStateTests

@Suite("What the watch page says its video is doing", .tags(.service))
struct YouTubePageVideoStateTests {
    @Test("The page's words are read as they are, and anything else is nothing to go on with", arguments: [
        ("playing", YouTubePageVideoState.playing),
        ("paused", .pausedFromOutside),
        ("stopped", .stopped),
        ("", .stopped),
        ("something new", .stopped),
    ])
    func reading(answer: String, state: YouTubePageVideoState) {
        #expect(YouTubePageVideoState(pageAnswer: answer) == state)
    }

    @Test("A page that gives no answer has nothing to go on with")
    func noAnswer() {
        #expect(YouTubePageVideoState(pageAnswer: nil) == .stopped)
    }

    @Test("A video that plays, or waits for data, is playing")
    func playing() throws {
        #expect(try self.ask(video: "{ paused: false, ended: false }") == .playing)
    }

    @Test("A video paused by neither Specto nor its end was paused from outside")
    func pausedFromOutside() throws {
        #expect(try self.ask(video: "{ paused: true, ended: false }") == .pausedFromOutside)
    }

    @Test("A video Specto paused for the viewer is left alone")
    func pausedByTheViewer() throws {
        #expect(try self.ask(video: "{ paused: true, ended: false }", nativePausePending: true) == .stopped)
    }

    @Test("A video that has ended is not one to start again")
    func ended() throws {
        #expect(try self.ask(video: "{ paused: true, ended: true }") == .stopped)
    }

    @Test("A page without a video has nothing to go on with")
    func noVideo() throws {
        #expect(try self.ask(video: "null") == .stopped)
    }

    /// Runs the script against a page that has `video` as its video element.
    private func ask(video: String, nativePausePending: Bool = false) throws -> YouTubePageVideoState {
        let context = try #require(JSContext())
        var thrown: String?
        context.exceptionHandler = { _, exception in thrown = exception?.toString() }
        context.evaluateScript("""
        var window = this;
        var __spectoNativePausePending = \(nativePausePending);
        var video = \(video);
        var document = { querySelector: function() { return video; } };
        """)
        let result = context.evaluateScript(YouTubePageVideoState.script)
        #expect(thrown == nil)
        return YouTubePageVideoState(pageAnswer: result?.isString == true ? result?.toString() : nil)
    }
}

// MARK: - WebVideoBackgroundKeeperTests

@Suite("Keeping a web video's sound going off screen", .tags(.service))
@MainActor
struct WebVideoBackgroundKeeperTests {
    private let keeper = WebVideoBackgroundKeeper(delay: .milliseconds(1), interval: .milliseconds(1), looks: 4)

    /// What the page answers, look after look; the last answer stands for every later look.
    private func run(
        answers: [YouTubePageVideoState],
        isWanted: @escaping @MainActor (_ look: Int) -> Bool = { _ in true }
    ) async -> (looks: Int, resumes: Int) {
        var looks = 0
        var resumes = 0
        await self.keeper.keepGoing(
            isWanted: { isWanted(looks) },
            videoState: {
                let answer = answers[min(looks, answers.count - 1)]
                looks += 1
                return answer
            },
            resume: { resumes += 1 }
        )
        return (looks, resumes)
    }

    @Test("A video WebKit paused is started again, and left alone once it plays")
    func startsAgain() async {
        let result = await self.run(answers: [.pausedFromOutside, .playing])

        #expect(result.resumes == 1)
        #expect(result.looks == 2)
    }

    @Test("A video that plays on by itself is not touched")
    func playsOn() async {
        let result = await self.run(answers: [.playing])

        #expect(result.resumes == 0)
        #expect(result.looks == 1)
    }

    @Test("A video the viewer paused, or one that ended, stays as it is")
    func stopped() async {
        let result = await self.run(answers: [.stopped])

        #expect(result.resumes == 0)
        #expect(result.looks == 1)
    }

    @Test("A start that does not take is made again, a few times and no more")
    func startDoesNotTake() async {
        let result = await self.run(answers: [.pausedFromOutside])

        #expect(result.resumes == 4)
        #expect(result.looks == 4)
    }

    @Test("Once the app is back on screen, or on another video, the page is not asked")
    func noLongerWanted() async {
        let result = await self.run(answers: [.pausedFromOutside], isWanted: { _ in false })

        #expect(result.resumes == 0)
        #expect(result.looks == 0)
    }

    @Test("An answer that comes after the app is back on screen starts nothing")
    func backWhileAsking() async {
        // Wanted when the page is asked, no longer wanted when it has answered.
        let result = await self.run(answers: [.pausedFromOutside], isWanted: { look in look == 0 })

        #expect(result.resumes == 0)
        #expect(result.looks == 1)
    }

    @Test("A watch that was called off starts nothing")
    func cancelled() async {
        let keeper = WebVideoBackgroundKeeper(delay: .seconds(30), interval: .seconds(30), looks: 4)
        var resumes = 0
        let watch = Task {
            await keeper.keepGoing(
                isWanted: { true },
                videoState: { .pausedFromOutside },
                resume: { resumes += 1 }
            )
        }
        watch.cancel()
        await watch.value

        #expect(resumes == 0)
    }
}

// MARK: - WebVideoLeavingNoteTests

@Suite("What the viewer left playing as the app left the screen", .tags(.service))
struct WebVideoLeavingNoteTests {
    @Test("A video that played when the app left is the one to keep going")
    func leftPlaying() {
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: "video")

        #expect(note.didEnterBackground(isPlaying: true) == "video")
    }

    @Test("Nothing played when the app left: nothing to keep going")
    func leftPaused() {
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: nil)

        #expect(note.didEnterBackground(isPlaying: false) == nil)
    }

    @Test("A pause made over the app, from Control Center, before the phone is locked is the viewer's")
    func pausedWhileNotActive() {
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: "video")

        // The service has heard of the pause by the time the app is in the background.
        #expect(note.didEnterBackground(isPlaying: false) == nil)
    }

    @Test("Passing through the app right after leaving it keeps the note, whatever the service still says")
    func passingThrough() {
        let left = ContinuousClock.now
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: "video")
        #expect(note.didEnterBackground(isPlaying: true, at: left) == "video")

        // Back two seconds later, never active, and away again: the service may still have
        // WebKit's pause from the first stay in the background.
        note.willEnterForeground(at: left.advanced(by: .seconds(2)))

        #expect(note.didEnterBackground(isPlaying: false, at: left.advanced(by: .seconds(3))) == "video")
    }

    @Test("A pause made from the lock screen stays one when the app is passed through later")
    func pausedInTheBackgroundThenPassingThrough() {
        let left = ContinuousClock.now
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: "video")
        #expect(note.didEnterBackground(isPlaying: true, at: left) == "video")

        // A minute away, with the service long caught up: what it says now is the viewer's pause.
        note.willEnterForeground(at: left.advanced(by: .seconds(60)))

        #expect(note.didEnterBackground(isPlaying: false, at: left.advanced(by: .seconds(61))) == nil)
    }

    @Test("A video still playing after a long stay is kept going when the app is passed through")
    func playingThenPassingThrough() {
        let left = ContinuousClock.now
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: "video")
        #expect(note.didEnterBackground(isPlaying: true, at: left) == "video")

        note.willEnterForeground(at: left.advanced(by: .seconds(60)))

        #expect(note.didEnterBackground(isPlaying: true, at: left.advanced(by: .seconds(61))) == "video")
    }

    @Test("A pause the viewer made stays one when the app is passed through later")
    func pausedThenPassingThrough() {
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: "video")
        #expect(note.didEnterBackground(isPlaying: false) == nil)

        note.willEnterForeground()

        #expect(note.didEnterBackground(isPlaying: false) == nil)
    }

    @Test("Each time the app stops being active, what plays is noted afresh")
    func notedAfresh() {
        var note = WebVideoLeavingNote()
        note.willResignActive(playingVideoId: "first")
        #expect(note.didEnterBackground(isPlaying: true) == "first")
        note.willEnterForeground()

        // Active again, and then leaving with nothing playing.
        note.willResignActive(playingVideoId: nil)

        #expect(note.didEnterBackground(isPlaying: false) == nil)
    }
}
