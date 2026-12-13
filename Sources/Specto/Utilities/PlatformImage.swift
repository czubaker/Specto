import SwiftUI

#if os(macOS)
    import AppKit

    /// The platform's image type: `NSImage` on the Mac, `UIImage` on iPhone, iPad and Apple Watch.
    typealias PlatformImage = NSImage
#else
    import UIKit

    /// The platform's image type: `NSImage` on the Mac, `UIImage` on iPhone, iPad and Apple Watch.
    typealias PlatformImage = UIImage
#endif

extension PlatformImage {
    /// An image of already decoded pixels, one point for each pixel.
    static func decoded(_ cgImage: CGImage) -> PlatformImage {
        #if os(macOS)
            NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
            UIImage(cgImage: cgImage)
        #endif
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
            self.init(nsImage: platformImage)
        #else
            self.init(uiImage: platformImage)
        #endif
    }
}
