import AppKit
import SwiftUI

// MARK: - PlayerBarVolumeSlider

/// The player bars' volume slider, in two shapes (ADR-0077):
/// - `.vertical`, in the Volume button's popover: a capsule that fills with
///   the brand accent from the bottom, the speaker at its foot.
/// - `.horizontal`, the Volume Slider item on the bar: the bar's own
///   timeline track and thumb, after a speaker that shows the level.
///
/// Dragging or clicking, scrolling over it, the arrow keys (with keyboard
/// navigation on) and VoiceOver's adjust actions all change it. Reaching 0%
/// or 100% while it's dragged or scrolled taps the trackpad once; a click
/// doesn't (ADR-0076).
struct PlayerBarVolumeSlider: View {
    @Binding var value: Double

    let axis: Axis
    let accent: Color
    var accessibilityIdentifier: String?
    /// True as an edit (a drag, a scroll step, a key press) starts, false as
    /// it ends.
    let onEditingChanged: (Bool) -> Void
    /// Each value an edit sets, in order.
    let onValueChanged: (Double) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var isHovering = false
    @State private var isDragging = false
    /// Resets when the drag ends *or* is cancelled; `onEnded` only covers the former.
    @GestureState private var isGestureActive = false
    @State private var scrollMonitor = PlayerBarVolumeScrollMonitor()

    private var clampedValue: Double {
        min(max(0, self.value), 1)
    }

    var body: some View {
        Group {
            switch self.axis {
            case .vertical: self.verticalBody
            case .horizontal: self.horizontalBody
            }
        }
        .opacity(self.isEnabled ? 1 : 0.38)
        .background {
            PlayerBarVolumeScrollAnchor(monitor: self.scrollMonitor)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onHover { hovering in
            self.isHovering = hovering
            if hovering, self.isEnabled {
                self.scrollMonitor.start { delta in
                    self.adjust(by: delta, isGesture: true)
                }
            } else {
                self.scrollMonitor.stop()
            }
        }
        .onDisappear {
            self.scrollMonitor.stop()
        }
        .onChange(of: self.isGestureActive) { _, isActive in
            if !isActive {
                self.endDragIfNeeded()
            }
        }
        // Keyboard navigation focus only, so a click doesn't leave a focus ring.
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            guard let step = self.keyStep(for: press.key) else { return .ignored }
            self.adjust(by: step, isGesture: false)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .volumeSliderAccessibilityIdentifier(self.accessibilityIdentifier)
        .accessibilityLabel(String(localized: "Volume"))
        .accessibilityValue("\(Int((self.clampedValue * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: self.adjust(by: PlayerBarVolumeSliderMetrics.keyboardStep, isGesture: false)
            case .decrement: self.adjust(by: -PlayerBarVolumeSliderMetrics.keyboardStep, isGesture: false)
            @unknown default: break
            }
        }
    }

    // MARK: Vertical

    /// The popover's capsule: the accent rises from the bottom, and the
    /// speaker at the foot turns white where it covers it.
    private var verticalBody: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            let fillHeight = height * self.clampedValue
            let frame = proxy.frame(in: .global)
            let glyph = Image(systemName: Self.symbol(for: self.clampedValue))
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, PlayerBarVolumeSliderMetrics.glyphBottomInset)

            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(self.verticalTrackColor)
                Rectangle()
                    .fill(self.accent)
                    .frame(height: fillHeight)
                glyph
                    .foregroundStyle(.secondary)
                glyph
                    .foregroundStyle(.white)
                    .mask(alignment: .bottom) {
                        Rectangle()
                            .frame(height: fillHeight)
                    }
            }
            .clipShape(Capsule())
            .contentShape(Capsule())
            .gesture(self.dragGesture { location in
                1 - (location.y - frame.minY) / height
            })
        }
        .frame(
            width: PlayerBarVolumeSliderMetrics.verticalSize.width,
            height: PlayerBarVolumeSliderMetrics.verticalSize.height
        )
        .scaleEffect(self.isDragging ? 1.04 : 1)
        .animation(PlayerBarSliderVisuals.thumbAnimation, value: self.isDragging)
        .animation(PlayerBarSliderVisuals.trackAnimation, value: self.isHovering)
    }

    private var verticalTrackColor: Color {
        let base: Color = self.colorScheme == .dark ? .white : .black
        let isActive = self.isHovering || self.isDragging
        if self.colorScheme == .dark {
            return base.opacity(isActive ? 0.18 : 0.13)
        }
        return base.opacity(isActive ? 0.12 : 0.08)
    }

    // MARK: Horizontal

    /// The bar item: the level's speaker, then a track like the timeline's.
    private var horizontalBody: some View {
        HStack(spacing: PlayerBarVolumeSliderMetrics.inlineGlyphSpacing) {
            Image(systemName: Self.symbol(for: self.clampedValue))
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: PlayerBarVolumeSliderMetrics.inlineGlyphWidth, alignment: .center)
                .accessibilityHidden(true)

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let frame = proxy.frame(in: .global)
                let fillWidth = width * self.clampedValue
                let thumbDiameter = PlayerBarSliderVisuals.thumbDiameter(
                    isHovering: self.isHovering,
                    isDragging: self.isDragging
                )

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(PlayerBarSliderVisuals.trackColor(
                            colorScheme: self.colorScheme,
                            isActive: self.isHovering || self.isDragging
                        ))
                        .frame(height: PlayerBarSliderVisuals.trackThickness)
                    Capsule()
                        .fill(self.accent)
                        .frame(width: fillWidth, height: PlayerBarSliderVisuals.trackThickness)
                    Circle()
                        .fill(self.accent)
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .offset(x: min(max(0, fillWidth - thumbDiameter / 2), max(0, width - thumbDiameter)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                // Global coordinates are never mirrored, so the leading edge is explicit.
                .gesture(self.dragGesture { location in
                    self.layoutDirection == .leftToRight
                        ? (location.x - frame.minX) / width
                        : (frame.maxX - location.x) / width
                })
            }
            .animation(PlayerBarSliderVisuals.thumbAnimation, value: self.isDragging)
            .animation(PlayerBarSliderVisuals.thumbAnimation, value: self.isHovering)
        }
        .frame(width: PlayerBarVolumeSliderMetrics.inlineWidth, height: PlayerBarVolumeSliderMetrics.inlineHeight)
        .contentShape(.rect)
    }

    // MARK: Editing

    /// A drag that sets the value where the pointer is, through `fraction`.
    private func dragGesture(fraction: @escaping (CGPoint) -> CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating(self.$isGestureActive) { _, isActive, _ in
                isActive = true
            }
            .onChanged { drag in
                guard self.isEnabled else { return }
                if !self.isDragging {
                    self.isDragging = true
                    self.onEditingChanged(true)
                }
                // A press alone is a click: only a drag that moved taps at an end.
                self.set(Double(fraction(drag.location)), isGesture: drag.translation != .zero)
            }
            .onEnded { _ in
                self.endDragIfNeeded()
            }
    }

    private func endDragIfNeeded() {
        guard self.isDragging else { return }
        self.isDragging = false
        self.onEditingChanged(false)
    }

    /// One discrete step (a key press, a scroll event, VoiceOver), reported as
    /// a complete edit so the volume commits.
    private func adjust(by delta: Double, isGesture: Bool) {
        guard self.isEnabled, !self.isDragging else { return }
        let newValue = min(max(self.clampedValue + delta, 0), 1)
        guard newValue != self.clampedValue else { return }
        self.onEditingChanged(true)
        self.set(newValue, isGesture: isGesture)
        self.onEditingChanged(false)
    }

    /// Sets the value. Only a trackpad or mouse gesture (a drag, scrolling)
    /// taps the trackpad on reaching an end; keys and VoiceOver don't (ADR-0076).
    private func set(_ newValue: Double, isGesture: Bool) {
        let oldValue = self.clampedValue
        let clamped = min(max(0, newValue), 1)
        guard oldValue != clamped else { return }
        self.value = clamped
        if isGesture, PlayerBarVolumeSliderMetrics.reachesBoundary(from: oldValue, to: clamped) {
            HapticService.sliderBoundary()
        }
        self.onValueChanged(clamped)
    }

    private func keyStep(for key: KeyEquivalent) -> Double? {
        let step = PlayerBarVolumeSliderMetrics.keyboardStep
        switch key {
        case .upArrow: return step
        case .downArrow: return -step
        case .leftArrow, .rightArrow:
            guard self.axis == .horizontal else { return nil }
            // The fill grows from the leading edge, which is on the right in RTL layouts.
            let towardTrailing = (key == .rightArrow) == (self.layoutDirection == .leftToRight)
            return towardTrailing ? step : -step
        default: return nil
        }
    }

    /// The speaker for a volume level, as the bars' Volume buttons show it.
    static func symbol(for volume: Double) -> String {
        if volume <= 0 {
            "speaker.slash.fill"
        } else if volume < 0.5 {
            "speaker.wave.1.fill"
        } else {
            "speaker.wave.2.fill"
        }
    }
}

// MARK: - PlayerBarVolumePopover

/// What the Volume button opens: the upright slider on a Liquid Glass
/// capsule, like the bar it rises from (material and a shadow before
/// macOS 26).
struct PlayerBarVolumePopover: View {
    @Binding var value: Double

    let accent: Color
    var accessibilityIdentifier: String?
    let onEditingChanged: (Bool) -> Void
    let onValueChanged: (Double) -> Void

    var body: some View {
        CompatGlassContainer(spacing: 0) {
            PlayerBarVolumeSlider(
                value: self.$value,
                axis: .vertical,
                accent: self.accent,
                accessibilityIdentifier: self.accessibilityIdentifier,
                onEditingChanged: self.onEditingChanged,
                onValueChanged: self.onValueChanged
            )
            .padding(PlayerBarVolumeSliderMetrics.popoverPadding)
            .compatGlass(in: .capsule)
            .compatGlassFallbackShadow(color: .black.opacity(0.2), radius: 10, y: 4)
        }
    }
}

// MARK: - PlayerBarVolumeSliderMetrics

enum PlayerBarVolumeSliderMetrics {
    /// The popover's capsule.
    static let verticalSize = CGSize(width: 30, height: 128)
    /// Glass around the popover's capsule, concentric with it.
    static let popoverPadding: CGFloat = 5
    static let popoverSize = CGSize(
        width: Self.verticalSize.width + Self.popoverPadding * 2,
        height: Self.verticalSize.height + Self.popoverPadding * 2
    )
    static let glyphBottomInset: CGFloat = 9
    /// The Volume Slider item: the speaker, then the track.
    static let inlineWidth: CGFloat = 104
    static let inlineHeight: CGFloat = 28
    static let inlineGlyphWidth: CGFloat = 18
    static let inlineGlyphSpacing: CGFloat = 6
    /// How far an arrow key, VoiceOver adjustment or wheel notch moves it.
    static let keyboardStep = 0.05
    /// Points of trackpad scrolling across the whole range.
    static let preciseScrollRange: CGFloat = 200

    /// Whether a change lands on 0% or 100% from inside the range.
    static func reachesBoundary(from oldValue: Double, to newValue: Double) -> Bool {
        (oldValue > 0 && newValue <= 0) || (oldValue < 1 && newValue >= 1)
    }

    /// The change a scroll event makes: a wheel notch is one step, trackpad
    /// scrolling is proportional. Up (or fingers up) is louder, whichever way
    /// the content scrolls.
    static func volumeChange(scrollingDeltaY: CGFloat, hasPreciseDeltas: Bool, isDirectionInverted: Bool) -> Double {
        let deviceDelta = isDirectionInverted ? -scrollingDeltaY : scrollingDeltaY
        if hasPreciseDeltas {
            return Double(deviceDelta / self.preciseScrollRange)
        }
        guard deviceDelta != 0 else { return 0 }
        return deviceDelta > 0 ? self.keyboardStep : -self.keyboardStep
    }
}

// MARK: - PlayerBarVolumeScrollMonitor

/// Turns scrolling over the slider into volume changes while the pointer is
/// on it, and keeps those scroll events from scrolling anything else.
///
/// It acts only on events in its anchor view's visible window: the popover
/// can hide (say, when the app goes to the background) without the slider
/// hearing that the pointer left, and the monitor must not keep taking the
/// app's scrolling then. `PlayerBarVolumeScrollLatch` decides which of
/// those events are the slider's.
@MainActor
final class PlayerBarVolumeScrollMonitor {
    /// The view the slider draws over; set by `PlayerBarVolumeScrollAnchor`.
    weak var anchorView: NSView?

    private var monitor: Any?
    private var onChange: ((Double) -> Void)?
    private var latch = PlayerBarVolumeScrollLatch()

    func start(onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        guard self.monitor == nil else { return }
        self.latch = PlayerBarVolumeScrollLatch()
        self.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let isHandled = MainActor.assumeIsolated {
                self?.handle(event) ?? false
            }
            return isHandled ? nil : event
        }
    }

    func stop() {
        self.onChange = nil
        guard let monitor = self.monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let anchorView = self.anchorView,
              let window = anchorView.window,
              window.isVisible,
              event.window === window
        else { return false }
        let isOverSlider = anchorView.convert(anchorView.bounds, to: nil).contains(event.locationInWindow)
        switch self.latch.action(phase: event.phase, momentumPhase: event.momentumPhase, isOverSlider: isOverSlider) {
        case .ignore:
            return false
        case .swallow:
            return true
        case .adjust:
            let change = PlayerBarVolumeSliderMetrics.volumeChange(
                scrollingDeltaY: event.scrollingDeltaY,
                hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                isDirectionInverted: event.isDirectionInvertedFromDevice
            )
            if change != 0 {
                self.onChange?(change)
            }
            return true
        }
    }
}

// MARK: - PlayerBarVolumeScrollLatch

/// Decides which scroll events belong to the volume slider.
///
/// A trackpad or Magic Mouse gesture is the slider's only if it began over
/// the slider; one that began over the page stays the page's when the
/// pointer drifts onto the slider. The momentum after a flick never changes
/// the volume, since no finger is on the trackpad then, but momentum from
/// the slider's own gesture is swallowed so the page doesn't scroll either.
/// A mouse wheel has no phases: each notch over the slider counts.
struct PlayerBarVolumeScrollLatch {
    enum Action: Equatable {
        /// Not the slider's: let the event through.
        case ignore
        /// The slider's, but it changes nothing.
        case swallow
        /// The slider's: change the volume.
        case adjust
    }

    private var ownsGesture = false
    private var ownsMomentum = false

    mutating func action(phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isOverSlider: Bool) -> Action {
        if !momentumPhase.isEmpty {
            let owned = self.ownsMomentum
            if momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled) {
                self.ownsMomentum = false
            }
            return owned ? .swallow : .ignore
        }
        if phase.isEmpty {
            return isOverSlider ? .adjust : .ignore
        }
        if phase.contains(.mayBegin) || phase.contains(.began) {
            self.ownsGesture = isOverSlider
            self.ownsMomentum = false
        }
        guard self.ownsGesture else { return .ignore }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            self.ownsGesture = false
            self.ownsMomentum = phase.contains(.ended)
            return .swallow
        }
        return .adjust
    }
}

// MARK: - PlayerBarVolumeScrollAnchor

/// An empty view behind the slider that tells its scroll monitor where the
/// slider is.
private struct PlayerBarVolumeScrollAnchor: NSViewRepresentable {
    let monitor: PlayerBarVolumeScrollMonitor

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        view.setAccessibilityElement(false)
        self.monitor.anchorView = view
        return view
    }

    func updateNSView(_ view: NSView, context _: Context) {
        self.monitor.anchorView = view
    }
}

// MARK: - Accessibility Helpers

private extension View {
    @ViewBuilder
    func volumeSliderAccessibilityIdentifier(_ identifier: String?) -> some View {
        if let identifier {
            self.accessibilityIdentifier(identifier)
        } else {
            self
        }
    }
}
