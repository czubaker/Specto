import Testing
@testable import Specto

@Suite("ScrollRowReveal")
struct ScrollRowRevealTests {
    @Test
    func revealsInStepsUpToTheTotal() {
        var reveal = ScrollRowReveal(initial: 6, step: 12)
        #expect(reveal.count == 6)

        reveal.revealMore(of: 40)
        #expect(reveal.count == 18)

        reveal.revealMore(of: 20)
        #expect(reveal.count == 20)

        reveal.revealMore(of: 20)
        #expect(reveal.count == 20)
    }

    @Test
    func keepsItsCountWhenTheListIsShorter() {
        var reveal = ScrollRowReveal(initial: 6, step: 12)
        reveal.revealMore(of: 3)
        #expect(reveal.count == 6)
    }
}
