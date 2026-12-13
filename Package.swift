// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Specto",
    defaultLocalization: "en",
    platforms: [
        .macOS("15.4"),
    ],
    products: [
        .executable(
            name: "Specto",
            targets: ["Specto"]
        ),
        .executable(
            name: "api-explorer",
            targets: ["APIExplorer"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.8.1"),
    ],
    targets: [
        // Main app executable
        .executableTarget(
            name: "Specto",
            dependencies: [
                "YouTubeAskCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            exclude: [
                "Resources/AppIcon.icon",
                "Resources/specto.icns",
                // The checked-in .lproj files are the SwiftPM/Xcode 26 runtime
                // resources. build-app.sh compiles the source catalog for the
                // packaged app to avoid duplicate .strings outputs in SwiftPM.
                "Resources/Localizable.xcstrings",
                // App Shortcut phrases belong in the main bundle, which only
                // build-app.sh assembles; it compiles this catalog there.
                "Resources/AppShortcuts.xcstrings",
            ],
            resources: [
                .process("Resources/Assets.xcassets"),
                .process("Resources/ar.lproj"),
                .process("Resources/be.lproj"),
                .process("Resources/be-Latn.lproj"),
                .process("Resources/cs.lproj"),
                .process("Resources/de.lproj"),
                .process("Resources/en.lproj"),
                .process("Resources/es.lproj"),
                .process("Resources/fr.lproj"),
                .process("Resources/id.lproj"),
                .process("Resources/it.lproj"),
                .process("Resources/ja.lproj"),
                .process("Resources/ko.lproj"),
                .process("Resources/nl.lproj"),
                .process("Resources/pl.lproj"),
                .process("Resources/pt.lproj"),
                .process("Resources/sv.lproj"),
                .process("Resources/tr.lproj"),
                .process("Resources/uk.lproj"),
                .process("Resources/zh-Hans.lproj"),
                .process("Resources/zh-Hant.lproj"),
                .process("Resources/Specto.sdef"),
                .copy("Extensions"),
                // Browser extensions for other browsers, which load them from
                // the app bundle (ADR-0059).
                .copy("BrowserExtensions"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        // API Explorer CLI tool
        .executableTarget(
            name: "APIExplorer",
            dependencies: ["YouTubeAskCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "APIExplorerTests",
            dependencies: ["APIExplorer"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Shared Foundation-only YouTube Ask parsing and safety core
        .target(
            name: "YouTubeAskCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        // Unit tests for the shared YouTube Ask core
        .testTarget(
            name: "YouTubeAskCoreTests",
            dependencies: ["YouTubeAskCore"],
            resources: [
                .process("Fixtures"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        // What the iPhone and Apple Watch apps send each other. Those apps are
        // Xcode targets (SpectoMobile.xcodeproj, ADR-0078) that compile this
        // folder themselves; it is a target here only so its tests run with
        // the rest, on the Mac.
        .target(
            name: "SpectoLink",
            path: "Sources/SpectoMobileShared/Link",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .testTarget(
            name: "SpectoLinkTests",
            dependencies: ["SpectoLink"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Unit tests
        .testTarget(
            name: "SpectoTests",
            dependencies: ["Specto"],
            // Tests for Apple-Intelligence-powered features are excluded
            // because the underlying APIs are macOS 26+ only and Swift
            // Testing's `@Test` / `@Suite` macros do not compose with
            // `@available(macOS 26, *)`.
            exclude: [
                "AIErrorHandlerTests.swift",
                "AIToolTests.swift",
                "CommandBarViewModelTests.swift",
                "CommandExecutorTests.swift",
                "CommandIntentParserTests.swift",
                "FoundationModelsOptimizedPromptIntegrationTests.swift",
                "FoundationModelsPromptLibraryTests.swift",
                "FoundationModelsServiceTests.swift",
                "FoundationModelsTests.swift",
                "MusicIntentIntegrationTests.swift",
                "MusicIntentTests.swift",
            ],
            resources: [
                .process("Fixtures"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
