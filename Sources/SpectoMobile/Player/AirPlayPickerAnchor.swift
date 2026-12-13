import SwiftUI
import WebKit

// MARK: - AirPlayPickerAnchor

/// The Mac has to tell WebKit where on screen its AirPlay menu should open. On iPhone and iPad the
/// picker is a system sheet that places itself, so there is nothing to prepare and no point to
/// give. The Mac's views make one of these and put `AirPlayPickerAnchorView` behind their AirPlay
/// button, so the iPad has both, doing nothing.
@MainActor
final class AirPlayPickerAnchor {
    var screenPoint: CGPoint? {
        nil
    }

    static func preparePicker(in _: WKWebView, at _: CGPoint?) {}
}

// MARK: - AirPlayPickerAnchorView

struct AirPlayPickerAnchorView: View {
    let anchor: AirPlayPickerAnchor

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
