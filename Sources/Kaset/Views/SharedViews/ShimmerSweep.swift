import AppKit
import SwiftUI

// MARK: - ShimmerSweep

/// A highlight that sweeps across its bounds, over and over, for loading
/// placeholders.
///
/// The sweep is a gradient layer driven by repeating Core Animation
/// animations, so the render server draws every frame. A SwiftUI animation
/// that never ends (`repeatForever`, or a `TimelineView(.animation)`) keeps
/// the main thread laying out and hit-testing the window on every display
/// refresh instead, for as long as a placeholder is on screen: that is while
/// a page loads or a video buffers, when the main thread is needed most.
/// (`EqualizerView` draws its bars the same way, for the same reason.)
struct ShimmerSweep: NSViewRepresentable {
    /// The band's opacities from its leading edge to its trailing edge.
    /// Beyond the band, the sweep keeps the first and last of them.
    var opacities: [Double]
    /// The band's width as a fraction of the view's.
    var bandFraction: CGFloat
    /// The band is never narrower than this.
    var minimumBandWidth: CGFloat = 0
    /// Where the band's leading edge starts and ends each sweep, in band
    /// widths before the view's leading edge and past its trailing edge.
    var leadIn: CGFloat
    var leadOut: CGFloat
    var duration: TimeInterval
    /// Black or white with the appearance, as text is.
    var color: NSColor = .labelColor
    /// Holds the band still in the middle; nil follows the system setting.
    var reduceMotion: Bool?

    func makeNSView(context _: Context) -> ShimmerSweepView {
        ShimmerSweepView()
    }

    func updateNSView(_ view: ShimmerSweepView, context: Context) {
        view.configure(ShimmerSweepView.Configuration(
            opacities: self.opacities,
            bandFraction: self.bandFraction,
            minimumBandWidth: self.minimumBandWidth,
            leadIn: self.leadIn,
            leadOut: self.leadOut,
            duration: self.duration,
            color: self.color,
            reduceMotion: self.reduceMotion ?? context.environment.accessibilityReduceMotion
        ))
    }

    /// Fills whatever it's offered: it's a background for a shape.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: ShimmerSweepView, context _: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

// MARK: - ShimmerSweepView

/// The gradient layer behind `ShimmerSweep`.
final class ShimmerSweepView: NSView {
    struct Configuration: Equatable {
        var opacities: [Double]
        var bandFraction: CGFloat
        var minimumBandWidth: CGFloat
        var leadIn: CGFloat
        var leadOut: CGFloat
        var duration: TimeInterval
        var color: NSColor
        var reduceMotion: Bool
    }

    /// The band's start and end points across the view, in unit coordinates.
    struct Sweep: Equatable {
        /// The band's width as a fraction of the view's.
        let band: CGFloat
        /// The band's leading edge at the start and the end of a sweep.
        let from: CGFloat
        let to: CGFloat

        init(configuration: Configuration, width: CGFloat) {
            let bandWidth = max(configuration.minimumBandWidth, width * configuration.bandFraction)
            self.band = width > 0 ? bandWidth / width : configuration.bandFraction
            self.from = -configuration.leadIn * self.band
            self.to = 1 + configuration.leadOut * self.band
        }

        /// The band at rest (Reduce Motion): centered.
        var resting: CGFloat {
            (1 - self.band) / 2
        }
    }

    /// Everything the layer's animations derive from.
    private struct AnimationState: Equatable {
        var sweep: Sweep
        var duration: TimeInterval
        var isAnimating: Bool
    }

    static let animationKey = "shimmerSweep"

    private(set) var configuration: Configuration?
    let gradientLayer = CAGradientLayer()
    private var animationState: AnimationState?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        self.gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        self.layer?.addSublayer(self.gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    /// Decorative: clicks belong to what's underneath.
    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    func configure(_ configuration: Configuration) {
        guard configuration != self.configuration else { return }
        self.configuration = configuration
        self.needsDisplay = true
        self.needsLayout = true
    }

    override func updateLayer() {
        guard let configuration else { return }
        // Layers hold fixed colors: resolve the dynamic one for this
        // appearance. Its own alpha stays (the label color is translucent),
        // scaled by each opacity as `.opacity` scales a SwiftUI color.
        var colors: [CGColor] = []
        self.effectiveAppearance.performAsCurrentDrawingAppearance {
            let base = configuration.color.cgColor
            colors = configuration.opacities.compactMap { base.copy(alpha: base.alpha * $0) }
        }
        // No fade from the old colors: what's under the band changes at once.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.gradientLayer.colors = colors
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.gradientLayer.frame = self.bounds
        CATransaction.commit()
        self.updateAnimation()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateAnimation()
    }

    /// Points the gradient at the band and, unless motion is reduced, sweeps
    /// it. Only when something it depends on changed: adding the animation
    /// again on every layout would be work for nothing.
    private func updateAnimation() {
        guard let configuration else { return }
        let sweep = Sweep(configuration: configuration, width: self.bounds.width)
        let state = AnimationState(
            sweep: sweep,
            duration: configuration.duration,
            isAnimating: !configuration.reduceMotion && self.window != nil && self.bounds.width > 0
        )
        guard state != self.animationState else { return }
        self.animationState = state

        let layer = self.gradientLayer
        layer.removeAnimation(forKey: Self.animationKey)
        let rest = state.isAnimating ? sweep.from : sweep.resting
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.startPoint = CGPoint(x: rest, y: 0.5)
        layer.endPoint = CGPoint(x: rest + sweep.band, y: 0.5)
        CATransaction.commit()
        guard state.isAnimating else { return }

        let start = CABasicAnimation(keyPath: "startPoint")
        start.fromValue = CGPoint(x: sweep.from, y: 0.5)
        start.toValue = CGPoint(x: sweep.to, y: 0.5)
        let end = CABasicAnimation(keyPath: "endPoint")
        end.fromValue = CGPoint(x: sweep.from + sweep.band, y: 0.5)
        end.toValue = CGPoint(x: sweep.to + sweep.band, y: 0.5)
        let group = CAAnimationGroup()
        group.animations = [start, end]
        group.duration = state.duration
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .linear)
        group.isRemovedOnCompletion = false
        // Every sweep of this length starts on the same beat, so placeholders
        // side by side move together, and one that lays out again doesn't
        // start over.
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        group.beginTime = (now / state.duration).rounded(.down) * state.duration
        layer.add(group, forKey: Self.animationKey)
    }
}
