import AppKit

/// Haptic feedback on Force Touch trackpads, only for gestures that have no
/// click of their own (ADR-0076): a slider reaching an end while it's dragged
/// or scrolled, and a swipe back passing the point where letting go goes back.
///
/// Never call it from a button, menu, or an action's completion: the trackpad
/// already clicks, and a second tick from the app reads as a double click.
@MainActor
enum HapticService {
    /// The gestures that get feedback.
    enum FeedbackType: CaseIterable {
        /// A volume slider reached 0% or 100% while being dragged or scrolled.
        case sliderBoundary
        /// A swipe back crossed the point where letting go goes back.
        case swipeThreshold

        /// Maps the feedback type to NSHapticFeedbackManager pattern.
        fileprivate var pattern: NSHapticFeedbackManager.FeedbackPattern {
            switch self {
            case .sliderBoundary:
                .levelChange
            case .swipeThreshold:
                .alignment
            }
        }
    }

    /// Whether haptic feedback is currently enabled.
    /// Checks both user preference and system accessibility settings.
    private static var isEnabled: Bool {
        // Respect user preference
        guard SettingsManager.shared.hapticFeedbackEnabled else {
            return false
        }

        // Respect system accessibility setting for reduced motion
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            return false
        }

        return true
    }

    /// Performs haptic feedback of the specified type.
    /// - Parameter type: The type of feedback to perform.
    static func perform(_ type: FeedbackType) {
        guard self.isEnabled else {
            DiagnosticsLogger.haptic.debug("Haptic feedback disabled, skipping \(String(describing: type))")
            return
        }

        DiagnosticsLogger.haptic.debug("Performing haptic feedback: \(String(describing: type))")

        NSHapticFeedbackManager.defaultPerformer.perform(
            type.pattern,
            performanceTime: .now
        )
    }

    /// Performs haptic feedback when a dragged or scrolled slider reaches 0% or 100%.
    static func sliderBoundary() {
        self.perform(.sliderBoundary)
    }

    /// Performs haptic feedback when a swipe back crosses its threshold.
    static func swipeThreshold() {
        self.perform(.swipeThreshold)
    }
}
