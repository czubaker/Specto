import SwiftUI

/// Where the iPhone, iPad and Apple Watch apps find their resources.
///
/// The Mac app is a SwiftPM executable and has to search for SwiftPM's resource bundle
/// (`Sources/Specto/Utilities/PackageResourceLookup.swift`). Xcode puts the mobile apps' resources
/// in the app bundle itself, so here the same name simply points at `Bundle.main`.
enum PackageResourceLookup {
    static let localizationBundle: Bundle? = Bundle.main

    /// Specto's brand color, the accent until the user picks another.
    static let defaultBrandAccent = Color("AccentColor", bundle: .main)
}
