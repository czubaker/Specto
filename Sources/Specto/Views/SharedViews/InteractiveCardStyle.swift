import SwiftUI

// MARK: - InteractiveCardStyle

/// A button style that provides hover and press feedback for card-like elements.
/// Scales up on hover, scales down on press, and shows a subtle shadow.
struct InteractiveCardStyle: ButtonStyle {
    /// Whether to show shadow on hover.
    var showShadow: Bool = true

    /// Scale factor when hovering.
    var hoverScale: CGFloat = 1.02

    /// Scale factor when pressed.
    var pressScale: CGFloat = 0.98

    /// Optional haptic feedback type to trigger on press.
    var hapticFeedback: HapticService.FeedbackType?

    @State private var isHovering = false

    /// Hover tracking is skipped entirely when hovering has no visual effect.
    /// Each `.onHover` adds a responder that SwiftUI hit-tests on every pointer
    /// move — including during scrolling — so cards that layer their own hover
    /// treatment on top of this style shouldn't pay for a second one.
    private var tracksHover: Bool {
        self.showShadow || self.hoverScale != 1
    }

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .scaleEffect(configuration.isPressed ? self.pressScale : (self.isHovering ? self.hoverScale : 1.0))
            .shadow(
                color: self.showShadow && self.isHovering ? .black.opacity(0.15) : .clear,
                radius: self.isHovering ? 12 : 0,
                x: 0,
                y: self.isHovering ? 4 : 0
            )
            .animation(AppAnimation.spring, value: configuration.isPressed)
            .animation(AppAnimation.spring, value: self.isHovering)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed, let feedback = hapticFeedback {
                    HapticService.perform(feedback)
                }
            }

        if self.tracksHover {
            label.onHover { hovering in
                self.isHovering = hovering
            }
        } else {
            label
        }
    }
}

// MARK: - InteractiveRowStyle

/// A button style for list rows with hover background highlight.
struct InteractiveRowStyle: ButtonStyle {
    /// Corner radius for the hover background.
    var cornerRadius: CGFloat = CornerRadius.medium

    /// Hover background color.
    var hoverColor: Color = .primary.opacity(0.06)

    /// Optional haptic feedback type to trigger on press.
    var hapticFeedback: HapticService.FeedbackType?

    /// Hover state from a parent that already tracks hover. When set, the style skips its
    /// own hover tracker, which adds up across the rows of a long list.
    var isHovered: Bool?

    @State private var isHovering = false

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if self.isHovered == nil {
            self.highlightedLabel(configuration, isHovered: self.isHovering)
                .onHover { hovering in
                    self.isHovering = hovering
                }
        } else {
            self.highlightedLabel(configuration, isHovered: self.isHovered == true)
        }
    }

    private func highlightedLabel(_ configuration: Configuration, isHovered: Bool) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: self.cornerRadius)
                    .fill(isHovered || configuration.isPressed ? self.hoverColor : .clear)
            )
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .animation(AppAnimation.quick, value: configuration.isPressed)
            .animation(AppAnimation.quick, value: isHovered)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed, let feedback = hapticFeedback {
                    HapticService.perform(feedback)
                }
            }
    }
}

// MARK: - PressableButtonStyle

/// A button style that provides subtle press feedback for icon buttons.
struct PressableButtonStyle: ButtonStyle {
    /// Scale factor when pressed.
    var pressScale: CGFloat = 0.9

    /// Optional haptic feedback type to trigger on press.
    var hapticFeedback: HapticService.FeedbackType?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? self.pressScale : 1.0)
            .opacity(configuration.isPressed ? 0.7 : 1.0)
            .animation(AppAnimation.quick, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed, let feedback = hapticFeedback {
                    HapticService.perform(feedback)
                }
            }
    }
}

// MARK: - ChipButtonStyle

/// A button style for filter chips: a capsule with a light grey fill, a
/// darker grey (not the accent) when selected, a touch darker under the
/// pointer, and a slight shrink when pressed. ``ChipBar`` lays a row of them
/// out; the label is plain text.
struct ChipButtonStyle: ButtonStyle {
    var isSelected: Bool

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .lineLimit(1)
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(self.fillOpacity(isPressed: configuration.isPressed)), in: .capsule)
            .contentShape(.capsule)
            .opacity(self.isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(AppAnimation.quick, value: self.isSelected)
            .animation(AppAnimation.quick, value: self.isHovering)
            .animation(AppAnimation.spring, value: configuration.isPressed)
            .onHover { hovering in
                self.isHovering = hovering
            }
    }

    private func fillOpacity(isPressed: Bool) -> Double {
        let highlighted = isPressed || (self.isHovering && self.isEnabled)
        if self.isSelected {
            return highlighted ? 0.2 : 0.16
        }
        return highlighted ? 0.1 : 0.06
    }
}

// MARK: - ThumbnailHoverLift

/// Lifts a card's artwork on hover: a slight scale over a soft shadow, as
/// Home's cards do. Only the artwork lifts, not the card's titles.
struct ThumbnailHoverLift<S: Shape>: ViewModifier {
    let isHovering: Bool
    /// The artwork's shape, so the shadow behind it matches (a circle for an artist).
    let shape: S

    func body(content: Content) -> some View {
        content
            .background {
                // Keep the stateful image outside the conditional branch.
                if self.isHovering {
                    self.shape
                        .fill(.black.opacity(0.15))
                        .blur(radius: 12)
                        .offset(y: 4)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(self.isHovering ? 1.02 : 1)
            .animation(AppAnimation.spring, value: self.isHovering)
    }
}

extension ThumbnailHoverLift where S == RoundedRectangle {
    /// Artwork in the cards' usual 8 pt rounded rectangle.
    init(isHovering: Bool) {
        self.init(isHovering: isHovering, shape: RoundedRectangle(cornerRadius: CornerRadius.medium, style: .continuous))
    }
}

// MARK: - Card Hover

extension EnvironmentValues {
    /// Whether the pointer is over the card around this view; set by
    /// ``SwiftUI/View/cardHoverTracking()``.
    @Entry var isCardHovered = false
}

extension View {
    /// Tracks the pointer over this card (its artwork and titles), for
    /// ``SwiftUI/View/cardArtworkHoverLift()`` on its artwork. One hover
    /// tracker per card.
    func cardHoverTracking() -> some View {
        self.modifier(CardHoverTrackingModifier())
    }

    /// Lifts this artwork while the pointer is over its card, as Home's cards do.
    func cardArtworkHoverLift() -> some View {
        self.modifier(CardArtworkHoverLiftModifier(shape: RoundedRectangle(cornerRadius: CornerRadius.medium, style: .continuous)))
    }

    /// Lifts this artwork, drawn in `shape`, while the pointer is over its card.
    func cardArtworkHoverLift(in shape: some Shape) -> some View {
        self.modifier(CardArtworkHoverLiftModifier(shape: shape))
    }
}

// MARK: - CardHoverTrackingModifier

private struct CardHoverTrackingModifier: ViewModifier {
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .environment(\.isCardHovered, self.isHovering)
            .onHover { hovering in
                self.isHovering = hovering
            }
    }
}

// MARK: - CardArtworkHoverLiftModifier

private struct CardArtworkHoverLiftModifier<S: Shape>: ViewModifier {
    @Environment(\.isCardHovered) private var isCardHovered
    let shape: S

    func body(content: Content) -> some View {
        content.modifier(ThumbnailHoverLift(isHovering: self.isCardHovered, shape: self.shape))
    }
}

// MARK: - Button Style Extensions

extension ButtonStyle where Self == InteractiveCardStyle {
    /// Interactive card style with hover scale and shadow effects.
    static var interactiveCard: InteractiveCardStyle {
        InteractiveCardStyle()
    }

    /// Interactive card style with custom parameters.
    static func interactiveCard(
        showShadow: Bool = true,
        hoverScale: CGFloat = 1.02,
        pressScale: CGFloat = 0.98,
        hapticFeedback: HapticService.FeedbackType? = nil
    ) -> InteractiveCardStyle {
        InteractiveCardStyle(
            showShadow: showShadow,
            hoverScale: hoverScale,
            pressScale: pressScale,
            hapticFeedback: hapticFeedback
        )
    }
}

extension ButtonStyle where Self == InteractiveRowStyle {
    /// Interactive row style with hover background.
    static var interactiveRow: InteractiveRowStyle {
        InteractiveRowStyle()
    }

    /// Interactive row style with custom corner radius, optional haptic feedback, and an
    /// optional hover state supplied by a parent that already tracks hover.
    static func interactiveRow(
        cornerRadius: CGFloat = 8,
        hapticFeedback: HapticService.FeedbackType? = nil,
        isHovered: Bool? = nil
    ) -> InteractiveRowStyle {
        InteractiveRowStyle(cornerRadius: cornerRadius, hapticFeedback: hapticFeedback, isHovered: isHovered)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    /// Pressable button style with scale feedback.
    static var pressable: PressableButtonStyle {
        PressableButtonStyle()
    }

    /// Pressable button style with optional haptic feedback.
    static func pressable(hapticFeedback: HapticService.FeedbackType?) -> PressableButtonStyle {
        PressableButtonStyle(hapticFeedback: hapticFeedback)
    }
}

extension ButtonStyle where Self == ChipButtonStyle {
    /// Chip button style for filter chips.
    static func chip(isSelected: Bool) -> ChipButtonStyle {
        ChipButtonStyle(isSelected: isSelected)
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 20) {
        // Card style preview
        Button {
            // Action
        } label: {
            VStack {
                Rectangle()
                    .fill(.blue.gradient)
                    .frame(width: 120, height: 120)
                    .clipShape(.rect(cornerRadius: 8))
                Text("Card")
                    .font(.caption)
            }
        }
        .buttonStyle(.interactiveCard)

        // Row style preview
        Button {
            // Action
        } label: {
            HStack {
                Circle()
                    .fill(.green)
                    .frame(width: 40, height: 40)
                Text("List Row")
                Spacer()
            }
            .padding(8)
        }
        .buttonStyle(.interactiveRow)
        .frame(width: 200)

        // Pressable button preview
        Button {
            // Action
        } label: {
            Image(systemName: "play.fill")
                .font(.title)
        }
        .buttonStyle(.pressable)
    }
    .padding()
}
