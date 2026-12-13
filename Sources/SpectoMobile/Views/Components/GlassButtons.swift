import SwiftUI

/// The Mac app styles its buttons through `LiquidGlassCompat`, which falls back to plain buttons
/// on macOS 15. The mobile apps start at iOS 26, so shared views get the native glass styles under
/// the same names.
extension View {
    func compatGlassButton() -> some View {
        self.buttonStyle(.glass)
    }

    func compatGlassProminentButton() -> some View {
        self.buttonStyle(.glassProminent)
    }
}
