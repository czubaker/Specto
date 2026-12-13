#if os(watchOS)
    import WatchKit
#else
    import UIKit
#endif

// MARK: - HapticService

/// Taps for actions, on the iPhone's Taptic Engine or on the wrist.
///
/// The Mac app's `HapticService` drives the Force Touch trackpad; shared view models call the same
/// names on every platform.
@MainActor
enum HapticService {
    enum FeedbackType {
        /// Play, pause, skip.
        case playbackAction
        /// Like, subscribe, save: something switched on or off.
        case toggle
        /// A slider reached its end.
        case sliderBoundary
        case navigation
        case success
        case error
    }

    static func perform(_ type: FeedbackType) {
        #if os(watchOS)
            let haptic: WKHapticType = switch type {
            case .playbackAction, .toggle, .navigation: .click
            case .sliderBoundary: .directionUp
            case .success: .success
            case .error: .failure
            }
            WKInterfaceDevice.current().play(haptic)
        #else
            switch type {
            case .playbackAction, .navigation:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .toggle:
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .sliderBoundary:
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            case .success:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .error:
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        #endif
    }

    static func playback() {
        self.perform(.playbackAction)
    }

    static func toggle() {
        self.perform(.toggle)
    }

    static func sliderBoundary() {
        self.perform(.sliderBoundary)
    }

    static func navigation() {
        self.perform(.navigation)
    }

    static func success() {
        self.perform(.success)
    }

    static func error() {
        self.perform(.error)
    }
}
