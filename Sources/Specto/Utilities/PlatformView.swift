// The Apple Watch has neither: it lays out with SwiftUI only.
#if os(macOS)
    import AppKit

    /// The platform's view type: `NSView` on the Mac, `UIView` on iPhone and iPad.
    typealias PlatformView = NSView
#elseif os(iOS)
    import UIKit

    /// The platform's view type: `NSView` on the Mac, `UIView` on iPhone and iPad.
    typealias PlatformView = UIView
#endif

#if os(macOS) || os(iOS)
    extension PlatformView {
        /// Makes the view fill `container` now and keep filling it as the container resizes.
        func fill(_ container: PlatformView) {
            self.translatesAutoresizingMaskIntoConstraints = true
            self.frame = container.bounds
            #if os(macOS)
                self.autoresizingMask = [.width, .height]
            #else
                self.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            #endif
        }
    }
#endif
