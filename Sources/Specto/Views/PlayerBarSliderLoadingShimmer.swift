import SwiftUI

// MARK: - PlayerBarSliderLoadingShimmer

/// The highlight that runs along the seek bar while playback loads. A
/// `ShimmerSweep`, drawn by the render server: animated in SwiftUI it kept
/// the main thread busy on every display refresh for as long as a video
/// buffered.
struct PlayerBarSliderLoadingShimmer: View {
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    var body: some View {
        #if os(macOS)
            // A band a third of the bar wide (42pt at least) that enters from
            // just before the bar and leaves just past it. With Reduce Motion it
            // rests in the middle, brighter.
            ShimmerSweep(
                opacities: self.reduceMotion ? [0, 0.28, 0.42, 0.28, 0] : [0, 0.08, 0.40, 0.08, 0],
                bandFraction: 0.34,
                minimumBandWidth: 42,
                leadIn: 1.25,
                leadOut: 0.25,
                duration: 1.05,
                color: self.colorScheme == .dark ? .white : .black,
                reduceMotion: self.reduceMotion
            )
            .clipShape(.capsule)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #else
            // The sweep is an AppKit layer's animation: on the iPad the band rests in the
            // middle, as the Mac's does with Reduce Motion.
            GeometryReader { proxy in
                let color: Color = self.colorScheme == .dark ? .white : .black
                LinearGradient(
                    colors: [0, 0.28, 0.42, 0.28, 0].map { color.opacity($0) },
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: max(proxy.size.width * 0.34, 42))
                .frame(maxWidth: .infinity)
            }
            .clipShape(.capsule)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #endif
    }
}
