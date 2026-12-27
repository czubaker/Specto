import Testing
@testable import Specto

@Suite(.serialized, .timeLimit(.minutes(1)))
struct CommandIntentParserTests {
    @available(macOS 26.0, *)
    private var parser: CommandIntentParser {
        CommandIntentParser()
    }

    @Test("Deterministic controls are parsed locally")
    func deterministicParsing() {
        guard #available(macOS 26.0, *) else { return }

        let expectations: [(query: String, request: CommandExecutor.Request)] = [
            ("pause", CommandExecutor.Request.pause),
            ("resume", CommandExecutor.Request.resume),
            ("skip this song", CommandExecutor.Request.skip),
            ("previous track", CommandExecutor.Request.previous),
            ("i like this", CommandExecutor.Request.like),
            ("dislike this song", CommandExecutor.Request.dislike),
            ("clear queue", CommandExecutor.Request.clearQueue),
            ("shuffle my queue", CommandExecutor.Request.shuffleQueue),
        ]
        for (query, request) in expectations {
            #expect(self.parser.deterministicRequest(for: query) == request, "\(query)")
        }
    }

    @Test("Fallback parser extracts searchable playback queries")
    func fallbackPlaybackQueryExtraction() {
        guard #available(macOS 26.0, *) else { return }

        #expect(
            self.parser.fallbackRequest(for: "Play something chill") ==
                .playSearch(query: "chill music", description: "something chill")
        )
    }

    @Test("Fallback parser routes explicit searches without AI")
    func fallbackExplicitSearchExtraction() {
        guard #available(macOS 26.0, *) else { return }

        #expect(
            self.parser.fallbackRequest(for: "Search for Billie Eilish") ==
                .openSearch(query: "Billie Eilish")
        )
    }

    @Test("Fallback parser extracts queue additions")
    func fallbackQueueExtraction() {
        guard #available(macOS 26.0, *) else { return }

        #expect(
            self.parser.fallbackRequest(for: "Add jazz to queue") ==
                .queueSearch(query: "jazz", description: "jazz")
        )
    }

    @Test("Queue inspection phrases are detected without being treated as commands")
    func queueInspectionDetection() {
        guard #available(macOS 26.0, *) else { return }

        #expect(self.parser.isQueueInspectionQuery("What's in my queue?"))
        #expect(self.parser.isQueueInspectionQuery("show my queue"))
        #expect(self.parser.isQueueInspectionQuery("What's playing next?"))
        #expect(self.parser.isQueueInspectionQuery("Tell me what's coming up"))
        #expect(!self.parser.isQueueInspectionQuery("clear my queue"))
        #expect(!self.parser.isQueueInspectionQuery("add jazz to queue"))
        #expect(!self.parser.isQueueInspectionQuery("show me Coming Up"))
        #expect(!self.parser.isQueueInspectionQuery("next track"))
    }
}
