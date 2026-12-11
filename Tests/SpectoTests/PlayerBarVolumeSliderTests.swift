import AppKit
import Foundation
import Testing
@testable import Specto

@Suite("PlayerBarVolumeSlider", .tags(.model))
@MainActor
struct PlayerBarVolumeSliderTests {
    private typealias Metrics = PlayerBarVolumeSliderMetrics

    @Test("The boundary tap fires on arriving at 0% or 100%, not while resting there")
    func boundaryOnArrival() {
        #expect(Metrics.reachesBoundary(from: 0.4, to: 0))
        #expect(Metrics.reachesBoundary(from: 0.6, to: 1))
        #expect(!Metrics.reachesBoundary(from: 0, to: 0))
        #expect(!Metrics.reachesBoundary(from: 1, to: 1))
        #expect(!Metrics.reachesBoundary(from: 0.4, to: 0.6))
        // Leaving an end is not reaching one.
        #expect(!Metrics.reachesBoundary(from: 0, to: 0.1))
        #expect(!Metrics.reachesBoundary(from: 1, to: 0.9))
    }

    @Test("A wheel notch moves one step; trackpad scrolling is proportional")
    func scrollChange() {
        let step = Metrics.keyboardStep
        #expect(Metrics.volumeChange(scrollingDeltaY: 3, hasPreciseDeltas: false, isDirectionInverted: false) == step)
        #expect(Metrics.volumeChange(scrollingDeltaY: -1, hasPreciseDeltas: false, isDirectionInverted: false) == -step)
        #expect(Metrics.volumeChange(scrollingDeltaY: 0, hasPreciseDeltas: false, isDirectionInverted: false) == 0)
        #expect(Metrics.volumeChange(scrollingDeltaY: 50, hasPreciseDeltas: true, isDirectionInverted: false) == 0.25)
    }

    @Test("Fingers up is louder whichever way the content scrolls")
    func scrollFollowsTheFingers() {
        let natural = Metrics.volumeChange(scrollingDeltaY: -20, hasPreciseDeltas: true, isDirectionInverted: true)
        let classic = Metrics.volumeChange(scrollingDeltaY: 20, hasPreciseDeltas: true, isDirectionInverted: false)
        #expect(natural == classic)
        #expect(natural > 0)
    }

    @Test("A trackpad gesture is the slider's only if it began over it, and its momentum never changes the volume")
    func scrollLatch() {
        var latch = PlayerBarVolumeScrollLatch()
        // Begun over the slider: changes it, even if the pointer drifts off.
        #expect(latch.action(phase: .mayBegin, momentumPhase: [], isOverSlider: true) == .adjust)
        #expect(latch.action(phase: .began, momentumPhase: [], isOverSlider: true) == .adjust)
        #expect(latch.action(phase: .changed, momentumPhase: [], isOverSlider: false) == .adjust)
        #expect(latch.action(phase: .ended, momentumPhase: [], isOverSlider: true) == .swallow)
        // Its momentum is swallowed, never applied.
        #expect(latch.action(phase: [], momentumPhase: .began, isOverSlider: true) == .swallow)
        #expect(latch.action(phase: [], momentumPhase: .changed, isOverSlider: true) == .swallow)
        #expect(latch.action(phase: [], momentumPhase: .ended, isOverSlider: true) == .swallow)
        #expect(latch.action(phase: [], momentumPhase: .changed, isOverSlider: true) == .ignore)

        // Begun over the page: stays the page's on the slider, momentum too.
        #expect(latch.action(phase: .began, momentumPhase: [], isOverSlider: false) == .ignore)
        #expect(latch.action(phase: .changed, momentumPhase: [], isOverSlider: true) == .ignore)
        #expect(latch.action(phase: .ended, momentumPhase: [], isOverSlider: true) == .ignore)
        #expect(latch.action(phase: [], momentumPhase: .began, isOverSlider: true) == .ignore)

        // A cancelled gesture leaves no momentum to swallow.
        #expect(latch.action(phase: .began, momentumPhase: [], isOverSlider: true) == .adjust)
        #expect(latch.action(phase: .cancelled, momentumPhase: [], isOverSlider: true) == .swallow)
        #expect(latch.action(phase: [], momentumPhase: .began, isOverSlider: true) == .ignore)
    }

    @Test("A mouse wheel notch counts over the slider only")
    func wheelOverSliderOnly() {
        var latch = PlayerBarVolumeScrollLatch()
        #expect(latch.action(phase: [], momentumPhase: [], isOverSlider: true) == .adjust)
        #expect(latch.action(phase: [], momentumPhase: [], isOverSlider: false) == .ignore)
    }

    @Test("The speaker shows silence, a low level, and a high level")
    func speakerSymbol() {
        #expect(PlayerBarVolumeSlider.symbol(for: 0) == "speaker.slash.fill")
        #expect(PlayerBarVolumeSlider.symbol(for: 0.2) == "speaker.wave.1.fill")
        #expect(PlayerBarVolumeSlider.symbol(for: 0.5) == "speaker.wave.2.fill")
        #expect(PlayerBarVolumeSlider.symbol(for: 1) == "speaker.wave.2.fill")
    }

    @Test("The popover's panel fits the capsule and its glass")
    func popoverFitsCapsule() {
        #expect(Metrics.popoverSize.width == Metrics.verticalSize.width + 2 * Metrics.popoverPadding)
        #expect(Metrics.popoverSize.height == Metrics.verticalSize.height + 2 * Metrics.popoverPadding)
    }

    @Test("The YouTube bar reserves the slider item's width")
    func youTubeBarReservesWidth() {
        for compact in [false, true] {
            let slider = YouTubePlayerBarMetrics.width(of: .volumeSlider, compact: compact)
            #expect(slider == Metrics.inlineWidth)
            #expect((slider ?? 0) > (YouTubePlayerBarMetrics.width(of: .volume, compact: compact) ?? 0))
        }
    }
}
