import AppKit
import Testing
@testable import Specto

@Suite("ShimmerSweep")
@MainActor
struct ShimmerSweepTests {
    private func configuration(
        bandFraction: CGFloat,
        minimumBandWidth: CGFloat = 0,
        leadIn: CGFloat,
        leadOut: CGFloat,
        reduceMotion: Bool = false
    ) -> ShimmerSweepView.Configuration {
        ShimmerSweepView.Configuration(
            opacities: [0, 0.4, 0],
            bandFraction: bandFraction,
            minimumBandWidth: minimumBandWidth,
            leadIn: leadIn,
            leadOut: leadOut,
            duration: 1,
            color: .labelColor,
            reduceMotion: reduceMotion
        )
    }

    @Test
    func skeletonBandCrossesFromOneWidthBeforeToTwoWidthsOn() {
        let sweep = ShimmerSweepView.Sweep(
            configuration: self.configuration(bandFraction: 1, leadIn: 1, leadOut: 1),
            width: 200
        )
        #expect(sweep.band == 1)
        #expect(sweep.from == -1)
        #expect(sweep.to == 2)
    }

    @Test
    func narrowBarKeepsTheBandsMinimumWidth() {
        let sweep = ShimmerSweepView.Sweep(
            configuration: self.configuration(bandFraction: 0.34, minimumBandWidth: 42, leadIn: 1.25, leadOut: 0.25),
            width: 100
        )
        #expect(abs(sweep.band - 0.42) < 0.0001)
        #expect(abs(sweep.from - -0.525) < 0.0001)
        #expect(abs(sweep.to - 1.105) < 0.0001)
        #expect(abs(sweep.resting - 0.29) < 0.0001)
    }

    @Test
    func sweepsOnlyInAWindow() {
        let view = ShimmerSweepView(frame: NSRect(x: 0, y: 0, width: 200, height: 10))
        view.configure(self.configuration(bandFraction: 1, leadIn: 1, leadOut: 1))
        view.layoutSubtreeIfNeeded()
        #expect(view.gradientLayer.animation(forKey: ShimmerSweepView.animationKey) == nil)

        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(view)
        view.layoutSubtreeIfNeeded()
        #expect(view.gradientLayer.animation(forKey: ShimmerSweepView.animationKey) != nil)

        view.removeFromSuperview()
        #expect(view.gradientLayer.animation(forKey: ShimmerSweepView.animationKey) == nil)
    }

    @Test
    func reduceMotionRestsTheBandInTheMiddle() {
        let view = ShimmerSweepView(frame: NSRect(x: 0, y: 0, width: 100, height: 4))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(view)
        view.configure(self.configuration(
            bandFraction: 0.34,
            minimumBandWidth: 42,
            leadIn: 1.25,
            leadOut: 0.25,
            reduceMotion: true
        ))
        view.layoutSubtreeIfNeeded()
        #expect(view.gradientLayer.animation(forKey: ShimmerSweepView.animationKey) == nil)
        #expect(abs(view.gradientLayer.startPoint.x - 0.29) < 0.0001)
        #expect(abs(view.gradientLayer.endPoint.x - 0.71) < 0.0001)
    }
}
