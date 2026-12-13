import WebKit

/// The Mac has to tell WebKit where on screen its AirPlay menu should open. On iPhone and iPad the
/// picker is a system sheet that places itself, so there is nothing to prepare.
@MainActor
enum AirPlayPickerAnchor {
    static func preparePicker(in _: WKWebView, at _: CGPoint?) {}
}
