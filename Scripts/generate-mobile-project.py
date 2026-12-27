#!/usr/bin/env python3
"""Writes SpectoMobile.xcodeproj, the Xcode project of Specto for iPhone, iPad and Apple Watch.

The Mac app is a SwiftPM target (Sources/Specto). The mobile apps are Xcode targets that compile
part of those same sources next to their own (ADR-0078). This script is where that part is listed:
change the lists below and run it again; don't edit project.pbxproj by hand.

    python3 Scripts/generate-mobile-project.py           # rewrite the project
    python3 Scripts/generate-mobile-project.py --check   # fail if the project is out of date

A folder below is a "synchronized" Xcode folder: every file in it belongs to the target, apart from
the ones listed as left out, so a new file in a shared folder joins the mobile apps by itself. Xcode
ignores a left-out *folder*, so files are left out one by one.
"""

from __future__ import annotations

import hashlib
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT = ROOT / "SpectoMobile.xcodeproj" / "project.pbxproj"

IOS = "SpectoMobile"
WATCH = "SpectoWatch"


@dataclass
class Folder:
    """A source folder that the listed targets compile whole, apart from `leave_out`."""

    path: str
    targets: tuple[str, ...]
    # Paths inside the folder, per target, that the target does not compile.
    leave_out: dict[str, list[str]] = field(default_factory=dict)


@dataclass
class Loose:
    """One file from a folder that the mobile apps don't take whole."""

    path: str
    targets: tuple[str, ...]


BOTH = (IOS, WATCH)

MAC_ONLY_MODELS = [
    # The command bar's models, tied to the Mac's player and Services/AI.
    "AI/CommandBarParseResult.swift",
    "AI/MusicIntent.swift",
]

# The main window's sections and its tab bar, which the iPad takes from the Mac and the Watch has
# no use for.
MAIN_WINDOW_MODELS = [
    "NavigationItem.swift",
    "TabBarLayout.swift",
    "YouTubeNavigationItem.swift",
    "YouTubeRoute.swift",
    "YouTubeSidebarOrder.swift",
]

MAC_ONLY_UTILITIES = [
    # AppKit: the Mac's windows, keyboard and artwork colors.
    "ColorExtractor.swift",
    "MainWindowLayout.swift",
    "PlaybackSpaceKeyMonitor.swift",
    "TextInputFocusState.swift",
    # Needs Services/AI.
    "IntelligenceModifier.swift",
    # Finds SwiftPM's resource bundle; the mobile apps have their own
    # (Sources/SpectoMobileShared/Platform/PackageResourceLookup.swift).
    "PackageResourceLookup.swift",
]

# What the Mac's views lean on, which the iPad takes with them and the Watch doesn't need.
VIEW_UTILITIES = [
    # Identifiers the Mac's views carry for its UI tests.
    "AccessibilityIdentifiers.swift",
    # Liquid Glass, with the macOS 15 fallback the iPad never takes.
    "LiquidGlassCompat.swift",
    "PlayerBarLayout.swift",
]

# The Guest library's parts that only the Mac uses: recording the music player's plays, and Move
# Library (ADR-0072), which edits through the Library page's actions.
GUEST_LIBRARY_MAC_ONLY = [
    "GoogleLibraryCopier.swift",
    "GuestHistoryRecorder.swift",
    "GuestLibraryUploader.swift",
    "LibraryMutationActions.swift",
]

FOLDERS: list[Folder] = [
    # The mobile apps' own code.
    Folder("Sources/SpectoMobile", (IOS,), {IOS: ["Info.plist"]}),
    Folder("Sources/SpectoWatch", (WATCH,), {WATCH: ["Info.plist"]}),
    # The Watch's SettingsManager: the iPhone and iPad app compiles the Mac's
    # (Sources/SpectoMobile/App/SettingsManager+Mobile.swift has its own settings).
    Folder("Sources/SpectoMobileShared", BOTH, {IOS: ["Platform/SettingsManager.swift"]}),
    # A SwiftPM module of its own for the Mac app and the API explorer; here it is compiled into
    # the app, so the shared files import it only where it exists (`#if canImport`).
    Folder("Sources/YouTubeAskCore", BOTH),
    # How a video is downloaded (ADR-0086). A SwiftPM module too, for the API explorer and its
    # tests on the Mac. It drives a web view, which the Watch doesn't have.
    Folder("Sources/SpectoDownloadCore", (IOS,)),
    # The data layer.
    Folder(
        "Sources/Specto/Models",
        BOTH,
        {
            IOS: MAC_ONLY_MODELS,
            WATCH: [
                *MAC_ONLY_MODELS,
                *MAIN_WINDOW_MODELS,
                # Foundation Models, which watchOS 26 doesn't have.
                "AI/LyricsSummary.swift",
                "AI/PlaylistChanges.swift",
                "AI/QueueAnalysisSummary.swift",
                "AI/VideoSummary.swift",
                # WebKit's web extensions.
                "ExtensionPermissions.swift",
            ],
        },
    ),
    Folder("Sources/Specto/Services/API", BOTH),
    Folder(
        "Sources/Specto/Utilities",
        BOTH,
        {IOS: MAC_ONLY_UTILITIES, WATCH: [*MAC_ONLY_UTILITIES, *VIEW_UTILITIES]},
    ),
    Folder(
        "Sources/Specto/ViewModels/YouTube",
        BOTH,
        {
            IOS: [
                # Needs Services/AI, whose Foundation Models calls are only marked for macOS.
                "YouTubeVideoSummaryViewModel.swift",
            ],
            WATCH: [
                "YouTubeVideoSummaryViewModel.swift",
                # Lyrics beside a music video: Services/Lyrics isn't on the Watch.
                "YouTubeLyricsViewModel.swift",
                # Save to Playlist's checkmarks, which reach into the YouTube player.
                "YouTubePlaylistMembership.swift",
            ],
        },
    ),
    # The Guest's library, kept on the device (ADR-0069): the API clients answer from it while the
    # Guest is the account. What only the Mac uses stays there (GUEST_LIBRARY_MAC_ONLY).
    Folder(
        "Sources/Specto/Services/Library",
        BOTH,
        {
            IOS: GUEST_LIBRARY_MAC_ONLY,
            WATCH: [*GUEST_LIBRARY_MAC_ONLY, "GuestWatchRecorder.swift"],
        },
    ),
    # Sign-in, the cookie store and the web extensions host all need WebKit, which the Watch
    # doesn't have: it gets its session from the iPhone (Sources/SpectoMobileShared/Link).
    Folder("Sources/Specto/Services/Auth", (IOS,)),
    Folder("Sources/Specto/Services/WebKit", (IOS,)),
    Folder("Sources/Specto/Services/Lyrics", (IOS,)),
]

SERVICES = "Sources/Specto/Services"
PLAYER = "Sources/Specto/Services/Player"
YOUTUBE_VIEWS = "Sources/Specto/Views/YouTube"

LOOSE: list[Loose] = [
    # What the Mac's main window hands its pages through the environment, for the Mac's views on
    # the iPad.
    Loose("Sources/Specto/Views/AppEnvironment.swift", (IOS,)),
    # What a tab of the toolbar's tab bar is, for the tab layouts in Models.
    Loose("Sources/Specto/Views/Toolbar/ToolbarTab.swift", (IOS,)),
    # What the API clients and view models lean on.
    Loose(f"{SERVICES}/YouTubeProtocols.swift", BOTH),
    Loose(f"{SERVICES}/SongLikeStatusManager.swift", BOTH),
    Loose(f"{SERVICES}/YouTubeSearchHistoryStore.swift", BOTH),
    # The Mac's settings, which the Mac's views on the iPad read and change. The iPhone and iPad
    # app adds its own (Sources/SpectoMobile/App/SettingsManager+Mobile.swift); the Watch has a
    # small class of the same name (Sources/SpectoMobileShared/Platform/SettingsManager.swift)
    # and shares only the language list.
    Loose(f"{SERVICES}/SettingsManager.swift", (IOS,)),
    Loose(f"{SERVICES}/SettingsManager+ContentLanguage.swift", BOTH),
    # The types of YouTube settings, what YouTube's grid zoom asks of the page on screen, and the
    # links and seeking timestamps of a description, which the iPad's wide window shows.
    Loose(f"{YOUTUBE_VIEWS}/AmbientBackdropStyle.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeDarkTheme.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeGridZoom.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeLinkedText.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePageRefresh.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeViewModelStore.swift", (IOS,)),
    # The cookie-to-request-header half of the cookie store, which has no WebKit in it. The iPhone
    # gets it with the rest of Services/WebKit; the Watch pairs it with its own store
    # (Sources/SpectoWatch/Platform/SessionCookieStore.swift).
    Loose(f"{SERVICES}/WebKit/WebKitManager+AuthMaterial.swift", (WATCH,)),
    # Sign-in and accounts: the protocols of the cookie store and auth service, the Mac's sign-in
    # sheet with the mobile app's own web view in it
    # (Sources/SpectoMobile/Views/Components/LoginWebView.swift), and what AccountService scopes
    # per account.
    Loose(f"{SERVICES}/Protocols.swift", (IOS,)),
    Loose("Sources/Specto/Views/LoginSheet.swift", (IOS,)),
    Loose(f"{SERVICES}/FavoritesManager.swift", BOTH),
    Loose(f"{SERVICES}/FavoritesManager+Convenience.swift", BOTH),
    Loose(f"{SERVICES}/FavoritesManager+SidebarPins.swift", BOTH),
    Loose(f"{SERVICES}/ExtensionsManager.swift", (IOS,)),
    # Installing the ad blocker add-on from its project's releases, as on the Mac.
    Loose(f"{SERVICES}/AddonInstaller.swift", (IOS,)),
    Loose(f"{SERVICES}/AddonArchive.swift", (IOS,)),
    Loose(f"{SERVICES}/URLHandler.swift", (IOS,)),
    # The Specto tour (ADR-0067), at the controls of the iPad's wide window: the Mac's planner,
    # progress and step card, with the iPad's own steps (Sources/SpectoMobile/iPad/IPadTour.swift).
    Loose(f"{SERVICES}/AppTour.swift", (IOS,)),
    Loose(f"{SERVICES}/WhatsNewVersionStore.swift", (IOS,)),
    Loose("Sources/Specto/Views/Tour/TourAnchor+View.swift", (IOS,)),
    # Its first card, the Mac's own, listing what the iPad has.
    Loose("Sources/Specto/Views/Tour/TourWelcomeView.swift", (IOS,)),
    # The YouTube player: the Mac's web player and its service, as they are. What they need from
    # the app around them (the full screen player, AirPlay, the web view class) is in
    # Sources/SpectoMobile/Player.
    Loose(f"{PLAYER}/YouTubePlayerService.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubePlayerService+Autoplay.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubePlayerService+Captions.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubePlayerService+ChannelPreferences.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubePlayerService+Queue.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubePlayerService+RemoteCommands.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubePlayerService+Seeking.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubePlayerService+WindowActions.swift", (IOS,)),
    Loose(f"{PLAYER}/YouTubeVideoWindowFullscreenPhase.swift", (IOS,)),
    Loose(f"{PLAYER}/WebPlaybackAudioOutput.swift", (IOS,)),
    Loose(f"{PLAYER}/WebPlaybackDocumentGeneration.swift", (IOS,)),
    Loose(f"{PLAYER}/WebPlaybackNavigationMap.swift", (IOS,)),
    Loose(f"{PLAYER}/WebVideoBackgroundKeeper.swift", (IOS,)),
    Loose(f"{PLAYER}/SleepTimer.swift", (IOS,)),
    # What the YouTube player answers to the Mac's unloader of paused pages (ADR-0074).
    Loose(f"{PLAYER}/PausedPlayerUnloader.swift", (IOS,)),
    # What the menus of albums, playlists and artists lean on: an album's songs made ready for
    # the queue (its artists and cover on each), and the links that are shared.
    Loose(f"{PLAYER}/QueueSongMetadata.swift", (IOS,)),
    Loose(f"{SERVICES}/ShareService.swift", (IOS,)),
    # The sleep timer's choices and the lines of a song's lyrics, drawn as on the Mac.
    Loose("Sources/Specto/Views/SharedViews/SleepTimerMenu.swift", (IOS,)),
    # The chip of a row to pick one thing from: Home's categories, a music search's kinds.
    Loose("Sources/Specto/Views/SharedViews/ChoiceChip.swift", (IOS,)),
    # The Mac's chip row and its menus drawn as chips: every chip row of the iPhone and the
    # iPad (the channel page, Search, Explore).
    Loose("Sources/Specto/Views/SharedViews/ChipBar.swift", (IOS,)),
    Loose("Sources/Specto/Views/YouTube/YouTubeSearchFiltersMenu.swift", (IOS,)),
    # What a page of the wide iPad window shows when it failed to load, and how far its content
    # stands from the window's sides: the Mac's. (The Mac's LoadingView is not here: its
    # skeleton is drawn by ShimmerSweep, an NSView.)
    Loose("Sources/Specto/Views/SharedViews/ErrorView.swift", (IOS,)),
    Loose("Sources/Specto/Views/SharedViews/DetailContentLayout.swift", (IOS,)),
    # The Mac's video card and its rail, drawn in every grid of the wide iPad window
    # (Sources/SpectoMobile/Views/Components/FeedVideoCard.swift, VideoGrid.swift).
    Loose("Sources/Specto/Views/YouTube/VideoCard.swift", (IOS,)),
    Loose("Sources/Specto/Views/SharedViews/CarouselShelf.swift", (IOS,)),
    Loose("Sources/Specto/Views/SyncedLyricsDisplayView.swift", (IOS,)),
    Loose(f"{SERVICES}/YouTubeChannelPlaybackPreferences.swift", (IOS,)),
    # YouTube Music's pages of shelves, on the Mac's own models (Sources/SpectoMobile/Music/
    # MusicBrowseScreens.swift draws them).
    Loose("Sources/Specto/ViewModels/MusicSectionsViewModel.swift", (IOS,)),
    Loose("Sources/Specto/ViewModels/MoodCategoryViewModel.swift", (IOS,)),
    # Podcasts, on the Mac's model too (Sources/SpectoMobile/Music/PodcastScreens.swift). The
    # model names the service that hides the Mac's sidebar row where there are no podcasts.
    Loose("Sources/Specto/ViewModels/PodcastsViewModel.swift", (IOS,)),
    Loose(f"{SERVICES}/PodcastsAvailabilityService.swift", (IOS,)),
    # YouTube Music's listening history, on the Mac's model (Sources/SpectoMobile/Music/
    # MusicHistoryScreen.swift).
    Loose("Sources/Specto/ViewModels/HistoryViewModel.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchWebView.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchWebView+Coordinator.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchWebView+DocumentGeneration.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchWebView+DocumentVolume.swift", (IOS,)),
    # The Lighter Video Player (ADR-0075); off on iPhone and iPad until they have a setting for it.
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchWebView+Embed.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeEmbedPlayer.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchWebView+RecoverySeek.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchWebView+Scripts.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchPlaybackLifecycle.swift", (IOS,)),
    # The rules of a reply's draft: the mention it starts with, and what moves with the field.
    Loose(f"{YOUTUBE_VIEWS}/CommentReplyDraft.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchSurfaceAttachment.swift", (IOS,)),
    # The Mac's YouTube player bar, which the iPad shows at the foot of a wide window
    # (Sources/SpectoMobile/iPad/IPadPlayerBar.swift), with the pieces it is built of and its
    # customization sheet. What it has of the Mac alone (the volume capsule, the window's
    # float-on-top, the tour) is behind `#if os(macOS)` in its files. Its scrolling title is
    # AppKit's through and through: the iPad has a title of its own of the same name
    # (Sources/SpectoMobile/iPad/PlayerBarMarqueeText.swift).
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBar.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBar+Platform.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBar+ChapterSegments.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBarButtons.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBarMenus.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBarMetrics.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBarSurfaceSlot.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBarTimelineLane.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBarTitleBlock.swift", (IOS,)),
    # The video's frame over the time line while it is dragged: the Mac's preview and the
    # storyboard it cuts the frame from.
    Loose(f"{YOUTUBE_VIEWS}/StoryboardHoverPreview.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/StoryboardSheet.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeChannelPlaybackMenu.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlayerBarPlace.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeSettingsMenuItems.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubePlaylistMembershipItems.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeQueuePanel.swift", (IOS,)),
    Loose(f"{YOUTUBE_VIEWS}/YouTubeWatchPageCustomization.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarCustomizationSheet.swift", (IOS,)),
    # The sheet's Tabs page, and the toolbar's tab bar it previews the tabs in.
    Loose("Sources/Specto/Views/TabBarCustomizationEditor.swift", (IOS,)),
    Loose("Sources/Specto/Views/Toolbar/ToolbarTabBar.swift", (IOS,)),
    # The account menu on the account picture of a wide iPad window (`IPadAccountMenu`).
    Loose("Sources/Specto/Views/AccountMenu.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarVisibility.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarAdIndicator.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarArtworkView.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarArtworkGlow.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarHeatmap.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarIconButton.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarIconMenu.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarItemRow.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarMetadataLink.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarProgressLane.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarSeekHold.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarSliderLoadingShimmer.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarSliderVisuals.swift", (IOS,)),
    Loose("Sources/Specto/Views/PlayerBarTimeline.swift", (IOS,)),
    Loose("Sources/Specto/Views/CachedAsyncImage.swift", (IOS,)),
]

# Resources of the Mac app that the mobile apps ship too. The string catalog is compiled by Xcode,
# so the .lproj mirrors that SwiftPM builds read stay out.
RESOURCES: list[Loose] = [
    Loose("Sources/Specto/Resources/Localizable.xcstrings", BOTH),
    Loose("Sources/Specto/Resources/Assets.xcassets", BOTH),
    Loose("Sources/Specto/Resources/AppIcon.icon", BOTH),
]

FILE_TYPES = {
    ".swift": "sourcecode.swift",
    ".xcstrings": "text.json.xcstrings",
    ".xcassets": "folder.assetcatalog",
    ".icon": "folder.iconcomposer.icon",
    ".xcconfig": "text.xcconfig",
    ".plist": "text.plist.xml",
}


def oid(*parts: str) -> str:
    """A stable 24-digit object ID, so the project only changes where the lists change."""
    return hashlib.md5("/".join(parts).encode()).hexdigest()[:24].upper()


def quote(value: str) -> str:
    safe = value.replace("_", "").replace(".", "").replace("/", "")
    return value if safe.isalnum() and value else '"' + value.replace('"', '\\"') + '"'


def settings_block(settings: dict[str, object], indent: str) -> str:
    lines = []
    for key in sorted(settings):
        value = settings[key]
        if isinstance(value, list):
            items = "".join(f"{indent}\t{quote(item)},\n" for item in value)
            lines.append(f"{indent}{key} = (\n{items}{indent});\n")
        else:
            lines.append(f"{indent}{key} = {quote(str(value))};\n")
    return "".join(lines)


PROJECT_SETTINGS = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "YES",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "COPY_PHASE_STRIP": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    # Sources/YouTubeAskCore marks what it shares with the Mac app `package`. The mobile apps
    # compile it into their own module, and `package` needs a package name to mean anything.
    "SWIFT_PACKAGE_NAME": "specto",
    # The same language mode and checks as the Mac app's SwiftPM target.
    "SWIFT_VERSION": "6.0",
}

PROJECT_DEBUG = {
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}

PROJECT_RELEASE = {
    "DEAD_CODE_STRIPPING": "YES",
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "VALIDATE_PRODUCT": "YES",
}

APP_SETTINGS = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "CODE_SIGN_STYLE": "Automatic",
    "GENERATE_INFOPLIST_FILE": "YES",
    "INFOPLIST_KEY_CFBundleDisplayName": "Specto",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
    "SWIFT_EMIT_LOC_STRINGS": "YES",
}

TARGET_SETTINGS = {
    IOS: {
        **APP_SETTINGS,
        "INFOPLIST_FILE": "Sources/SpectoMobile/Info.plist",
        "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.entertainment",
        "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents": "YES",
        "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
        "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": (
            "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown"
            " UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"
        ),
        "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone": (
            "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft"
            " UIInterfaceOrientationLandscapeRight"
        ),
        "IPHONEOS_DEPLOYMENT_TARGET": "$(SPECTO_IOS_DEPLOYMENT_TARGET)",
        "PRODUCT_BUNDLE_IDENTIFIER": "$(SPECTO_BUNDLE_ID)",
        # The module is named Specto, like the Mac app's, so shared code reads the same.
        "PRODUCT_NAME": "Specto",
        "SDKROOT": "iphoneos",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SUPPORTS_MACCATALYST": "NO",
        "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
        "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD": "NO",
        "TARGETED_DEVICE_FAMILY": "1,2",
    },
    WATCH: {
        **APP_SETTINGS,
        "INFOPLIST_FILE": "Sources/SpectoWatch/Info.plist",
        "INFOPLIST_KEY_UISupportedInterfaceOrientations": (
            "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown"
        ),
        "INFOPLIST_KEY_WKCompanionAppBundleIdentifier": "$(SPECTO_BUNDLE_ID)",
        "PRODUCT_BUNDLE_IDENTIFIER": "$(SPECTO_BUNDLE_ID).watchkitapp",
        "PRODUCT_NAME": "SpectoWatch",
        "SDKROOT": "watchos",
        "SKIP_INSTALL": "YES",
        "TARGETED_DEVICE_FAMILY": "4",
        "WATCHOS_DEPLOYMENT_TARGET": "$(SPECTO_WATCHOS_DEPLOYMENT_TARGET)",
    },
}

PRODUCTS = {IOS: "Specto.app", WATCH: "SpectoWatch.app"}


def check_paths() -> None:
    missing = []
    for folder in FOLDERS:
        base = ROOT / folder.path
        if not base.is_dir():
            missing.append(folder.path)
            continue
        for target, paths in folder.leave_out.items():
            if target not in folder.targets:
                missing.append(f"{folder.path}: leaves files out of {target}, which doesn't have it")
            missing += [f"{folder.path}/{path}" for path in paths if not (base / path).exists()]
    for item in LOOSE + RESOURCES:
        if not (ROOT / item.path).exists():
            missing.append(item.path)
    if missing:
        sys.exit("generate-mobile-project: no such path:\n  " + "\n  ".join(missing))


def generate() -> str:
    """The project file. One long template, so it can be read beside a project Xcode wrote."""
    project_id = oid("project")
    main_group = oid("group", "main")
    products_group = oid("group", "products")
    config_group = oid("group", "config")
    shared_group = oid("group", "shared-files")
    xcconfig_ref = oid("file", "Config/Mobile.xcconfig")
    target_ids = {name: oid("target", name) for name in (IOS, WATCH)}
    product_refs = {name: oid("product", name) for name in (IOS, WATCH)}

    def file_ref(path: str) -> str:
        return oid("file", path)

    def build_file(path: str, target: str) -> str:
        return oid("build-file", path, target)

    def folder_ref(path: str) -> str:
        return oid("folder", path)

    def exception_ref(path: str, target: str) -> str:
        return oid("exceptions", path, target)

    out: list[str] = []
    add = out.append
    add("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 77;\n\tobjects = {\n\n")

    # PBXBuildFile
    add("/* Begin PBXBuildFile section */\n")
    embed_watch = oid("build-file", "embed-watch")
    add(
        f"\t\t{embed_watch} /* SpectoWatch.app in Embed Watch Content */ = {{isa = PBXBuildFile; "
        f"fileRef = {product_refs[WATCH]} /* SpectoWatch.app */; "
        "settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; };\n"
    )
    for item in LOOSE + RESOURCES:
        leaf = Path(item.path).name
        phase = "Resources" if item in RESOURCES else "Sources"
        for target in item.targets:
            add(
                f"\t\t{build_file(item.path, target)} /* {leaf} in {phase} */ = "
                f"{{isa = PBXBuildFile; fileRef = {file_ref(item.path)} /* {leaf} */; }};\n"
            )
    add("/* End PBXBuildFile section */\n\n")

    # PBXContainerItemProxy
    proxy = oid("proxy", WATCH)
    add("/* Begin PBXContainerItemProxy section */\n")
    add(
        f"\t\t{proxy} /* PBXContainerItemProxy */ = {{\n\t\t\tisa = PBXContainerItemProxy;\n"
        f"\t\t\tcontainerPortal = {project_id} /* Project object */;\n\t\t\tproxyType = 1;\n"
        f"\t\t\tremoteGlobalIDString = {target_ids[WATCH]};\n\t\t\tremoteInfo = {WATCH};\n\t\t}};\n"
    )
    add("/* End PBXContainerItemProxy section */\n\n")

    # PBXCopyFilesBuildPhase
    embed_phase = oid("phase", "embed-watch")
    add("/* Begin PBXCopyFilesBuildPhase section */\n")
    add(
        f"\t\t{embed_phase} /* Embed Watch Content */ = {{\n\t\t\tisa = PBXCopyFilesBuildPhase;\n"
        "\t\t\tbuildActionMask = 2147483647;\n"
        '\t\t\tdstPath = "$(CONTENTS_FOLDER_PATH)/Watch";\n\t\t\tdstSubfolderSpec = 16;\n'
        f"\t\t\tfiles = (\n\t\t\t\t{embed_watch} /* SpectoWatch.app in Embed Watch Content */,\n\t\t\t);\n"
        '\t\t\tname = "Embed Watch Content";\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n'
    )
    add("/* End PBXCopyFilesBuildPhase section */\n\n")

    # PBXFileReference
    add("/* Begin PBXFileReference section */\n")
    for name in (IOS, WATCH):
        add(
            f"\t\t{product_refs[name]} /* {PRODUCTS[name]} */ = {{isa = PBXFileReference; "
            f"explicitFileType = wrapper.application; includeInIndex = 0; path = {PRODUCTS[name]}; "
            "sourceTree = BUILT_PRODUCTS_DIR; };\n"
        )
    add(
        f"\t\t{xcconfig_ref} /* Mobile.xcconfig */ = {{isa = PBXFileReference; "
        "lastKnownFileType = text.xcconfig; path = Mobile.xcconfig; sourceTree = \"<group>\"; };\n"
    )
    for item in LOOSE + RESOURCES:
        leaf = Path(item.path).name
        kind = FILE_TYPES[Path(item.path).suffix]
        add(
            f"\t\t{file_ref(item.path)} /* {leaf} */ = {{isa = PBXFileReference; "
            f"lastKnownFileType = {kind}; name = {quote(leaf)}; path = {quote(item.path)}; "
            'sourceTree = SOURCE_ROOT; };\n'
        )
    add("/* End PBXFileReference section */\n\n")

    # Exceptions and synchronized folders
    add("/* Begin PBXFileSystemSynchronizedBuildFileExceptionSet section */\n")
    for folder in FOLDERS:
        for target in folder.targets:
            paths = folder.leave_out.get(target)
            if not paths:
                continue
            listed = "".join(f"\t\t\t\t{quote(path)},\n" for path in sorted(paths))
            add(
                f"\t\t{exception_ref(folder.path, target)} /* Exceptions for \"{folder.path}\" folder in "
                f"\"{target}\" target */ = {{\n\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;\n"
                f"\t\t\tmembershipExceptions = (\n{listed}\t\t\t);\n"
                f"\t\t\ttarget = {target_ids[target]} /* {target} */;\n\t\t}};\n"
            )
    add("/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */\n\n")

    add("/* Begin PBXFileSystemSynchronizedRootGroup section */\n")
    for folder in FOLDERS:
        exceptions = "".join(
            f"\t\t\t\t{exception_ref(folder.path, target)} /* Exceptions for \"{folder.path}\" folder in "
            f"\"{target}\" target */,\n"
            for target in folder.targets
            if folder.leave_out.get(target)
        )
        exceptions_block = f"\t\t\texceptions = (\n{exceptions}\t\t\t);\n" if exceptions else ""
        add(
            f"\t\t{folder_ref(folder.path)} /* {folder.path} */ = {{\n"
            f"\t\t\tisa = PBXFileSystemSynchronizedRootGroup;\n{exceptions_block}"
            f"\t\t\tname = {quote(folder.path.removeprefix('Sources/'))};\n"
            f"\t\t\tpath = {quote(folder.path)};\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n"
        )
    add("/* End PBXFileSystemSynchronizedRootGroup section */\n\n")

    # Frameworks
    add("/* Begin PBXFrameworksBuildPhase section */\n")
    for name in (IOS, WATCH):
        add(
            f"\t\t{oid('phase', 'frameworks', name)} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n"
            "\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n"
            "\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n"
        )
    add("/* End PBXFrameworksBuildPhase section */\n\n")

    # Groups
    add("/* Begin PBXGroup section */\n")
    folder_children = "".join(f"\t\t\t\t{folder_ref(folder.path)} /* {folder.path} */,\n" for folder in FOLDERS)
    add(
        f"\t\t{main_group} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{folder_children}"
        f"\t\t\t\t{shared_group} /* Shared files */,\n\t\t\t\t{config_group} /* Config */,\n"
        f"\t\t\t\t{products_group} /* Products */,\n\t\t\t);\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n"
    )
    loose_children = "".join(
        f"\t\t\t\t{file_ref(item.path)} /* {Path(item.path).name} */,\n" for item in LOOSE + RESOURCES
    )
    add(
        f"\t\t{shared_group} /* Shared files */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{loose_children}"
        "\t\t\t);\n\t\t\tname = \"Shared files\";\n\t\t\tsourceTree = \"<group>\";\n\t\t};\n"
    )
    add(
        f"\t\t{config_group} /* Config */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
        f"\t\t\t\t{xcconfig_ref} /* Mobile.xcconfig */,\n\t\t\t);\n\t\t\tpath = Config;\n"
        "\t\t\tsourceTree = \"<group>\";\n\t\t};\n"
    )
    product_children = "".join(
        f"\t\t\t\t{product_refs[name]} /* {PRODUCTS[name]} */,\n" for name in (IOS, WATCH)
    )
    add(
        f"\t\t{products_group} /* Products */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{product_children}"
        "\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = \"<group>\";\n\t\t};\n"
    )
    add("/* End PBXGroup section */\n\n")

    # Targets
    dependency = oid("dependency", WATCH)
    add("/* Begin PBXNativeTarget section */\n")
    for name in (IOS, WATCH):
        phases = [
            f"\t\t\t\t{oid('phase', 'sources', name)} /* Sources */,\n",
            f"\t\t\t\t{oid('phase', 'frameworks', name)} /* Frameworks */,\n",
            f"\t\t\t\t{oid('phase', 'resources', name)} /* Resources */,\n",
        ]
        dependencies = ""
        if name == IOS:
            phases.append(f"\t\t\t\t{embed_phase} /* Embed Watch Content */,\n")
            dependencies = f"\t\t\t\t{dependency} /* PBXTargetDependency */,\n"
        synced = "".join(
            f"\t\t\t\t{folder_ref(folder.path)} /* {folder.path} */,\n"
            for folder in FOLDERS
            if name in folder.targets
        )
        add(
            f"\t\t{target_ids[name]} /* {name} */ = {{\n\t\t\tisa = PBXNativeTarget;\n"
            f"\t\t\tbuildConfigurationList = {oid('config-list', name)} /* Build configuration list for "
            f"PBXNativeTarget \"{name}\" */;\n\t\t\tbuildPhases = (\n{''.join(phases)}\t\t\t);\n"
            f"\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n{dependencies}\t\t\t);\n"
            f"\t\t\tfileSystemSynchronizedGroups = (\n{synced}\t\t\t);\n\t\t\tname = {name};\n"
            f"\t\t\tproductName = {name};\n"
            f"\t\t\tproductReference = {product_refs[name]} /* {PRODUCTS[name]} */;\n"
            '\t\t\tproductType = "com.apple.product-type.application";\n\t\t};\n'
        )
    add("/* End PBXNativeTarget section */\n\n")

    # Project
    add("/* Begin PBXProject section */\n")
    target_attributes = "".join(
        f"\t\t\t\t\t{target_ids[name]} = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 26.2;\n\t\t\t\t\t}};\n"
        for name in (IOS, WATCH)
    )
    targets = "".join(f"\t\t\t\t{target_ids[name]} /* {name} */,\n" for name in (IOS, WATCH))
    add(
        f"\t\t{project_id} /* Project object */ = {{\n\t\t\tisa = PBXProject;\n\t\t\tattributes = {{\n"
        "\t\t\t\tBuildIndependentTargetsInParallel = 1;\n\t\t\t\tLastSwiftUpdateCheck = 2620;\n"
        f"\t\t\t\tLastUpgradeCheck = 2620;\n\t\t\t\tTargetAttributes = {{\n{target_attributes}\t\t\t\t}};\n"
        f"\t\t\t}};\n\t\t\tbuildConfigurationList = {oid('config-list', 'project')} /* Build configuration "
        "list for PBXProject \"SpectoMobile\" */;\n\t\t\tdevelopmentRegion = en;\n"
        "\t\t\thasScannedForEncodings = 0;\n\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t);\n"
        f"\t\t\tmainGroup = {main_group};\n\t\t\tminimizedProjectReferenceProxies = 1;\n"
        f"\t\t\tpreferredProjectObjectVersion = 77;\n\t\t\tproductRefGroup = {products_group} "
        f"/* Products */;\n\t\t\tprojectDirPath = \"\";\n\t\t\tprojectRoot = \"\";\n\t\t\ttargets = (\n{targets}"
        "\t\t\t);\n\t\t};\n"
    )
    add("/* End PBXProject section */\n\n")

    # Resources and sources
    for phase, isa, items in (
        ("Resources", "PBXResourcesBuildPhase", RESOURCES),
        ("Sources", "PBXSourcesBuildPhase", LOOSE),
    ):
        add(f"/* Begin {isa} section */\n")
        for name in (IOS, WATCH):
            files = "".join(
                f"\t\t\t\t{build_file(item.path, name)} /* {Path(item.path).name} in {phase} */,\n"
                for item in items
                if name in item.targets
            )
            add(
                f"\t\t{oid('phase', phase.lower(), name)} /* {phase} */ = {{\n\t\t\tisa = {isa};\n"
                f"\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{files}\t\t\t);\n"
                "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n"
            )
        add(f"/* End {isa} section */\n\n")

    # Dependency of the iPhone app on the Watch app it carries
    add("/* Begin PBXTargetDependency section */\n")
    add(
        f"\t\t{dependency} /* PBXTargetDependency */ = {{\n\t\t\tisa = PBXTargetDependency;\n"
        f"\t\t\ttarget = {target_ids[WATCH]} /* {WATCH} */;\n"
        f"\t\t\ttargetProxy = {proxy} /* PBXContainerItemProxy */;\n\t\t}};\n"
    )
    add("/* End PBXTargetDependency section */\n\n")

    # Build configurations
    add("/* Begin XCBuildConfiguration section */\n")
    for config, extra in (("Debug", PROJECT_DEBUG), ("Release", PROJECT_RELEASE)):
        add(
            f"\t\t{oid('config', 'project', config)} /* {config} */ = {{\n\t\t\tisa = XCBuildConfiguration;\n"
            f"\t\t\tbaseConfigurationReference = {xcconfig_ref} /* Mobile.xcconfig */;\n"
            f"\t\t\tbuildSettings = {{\n{settings_block({**PROJECT_SETTINGS, **extra}, chr(9) * 4)}\t\t\t}};\n"
            f"\t\t\tname = {config};\n\t\t}};\n"
        )
    for name in (IOS, WATCH):
        for config in ("Debug", "Release"):
            add(
                f"\t\t{oid('config', name, config)} /* {config} */ = {{\n\t\t\tisa = XCBuildConfiguration;\n"
                f"\t\t\tbuildSettings = {{\n{settings_block(TARGET_SETTINGS[name], chr(9) * 4)}\t\t\t}};\n"
                f"\t\t\tname = {config};\n\t\t}};\n"
            )
    add("/* End XCBuildConfiguration section */\n\n")

    add("/* Begin XCConfigurationList section */\n")
    for owner, kind in (("project", 'PBXProject "SpectoMobile"'), (IOS, f'PBXNativeTarget "{IOS}"'), (WATCH, f'PBXNativeTarget "{WATCH}"')):
        add(
            f"\t\t{oid('config-list', owner)} /* Build configuration list for {kind} */ = {{\n"
            "\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n"
            f"\t\t\t\t{oid('config', owner, 'Debug')} /* Debug */,\n"
            f"\t\t\t\t{oid('config', owner, 'Release')} /* Release */,\n\t\t\t);\n"
            "\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t};\n"
        )
    add("/* End XCConfigurationList section */\n\n")

    add(f"\t}};\n\trootObject = {project_id} /* Project object */;\n}}\n")
    return "".join(out)


def scheme(target: str) -> str:
    """A shared scheme, so `xcodebuild -scheme` works on a fresh checkout and in CI."""
    reference = (
        "            <BuildableReference\n"
        '               BuildableIdentifier = "primary"\n'
        f'               BlueprintIdentifier = "{oid("target", target)}"\n'
        f'               BuildableName = "{PRODUCTS[target]}"\n'
        f'               BlueprintName = "{target}"\n'
        '               ReferencedContainer = "container:SpectoMobile.xcodeproj">\n'
        "            </BuildableReference>\n"
    )
    runnable = (
        '      <BuildableProductRunnable\n         runnableDebuggingMode = "0">\n'
        f"{reference}      </BuildableProductRunnable>\n"
    )
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n<Scheme\n   LastUpgradeVersion = "2620"\n   version = "1.7">\n'
        '   <BuildAction\n      parallelizeBuildables = "YES"\n      buildImplicitDependencies = "YES">\n'
        "      <BuildActionEntries>\n         <BuildActionEntry\n"
        '            buildForTesting = "YES"\n            buildForRunning = "YES"\n'
        '            buildForProfiling = "YES"\n            buildForArchiving = "YES"\n'
        f'            buildForAnalyzing = "YES">\n{reference}         </BuildActionEntry>\n'
        "      </BuildActionEntries>\n   </BuildAction>\n"
        '   <TestAction\n      buildConfiguration = "Debug"\n'
        '      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"\n'
        '      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"\n'
        '      shouldUseLaunchSchemeArgsEnv = "YES"\n      shouldAutocreateTestPlan = "YES">\n   </TestAction>\n'
        '   <LaunchAction\n      buildConfiguration = "Debug"\n'
        '      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"\n'
        '      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"\n'
        '      launchStyle = "0"\n      useCustomWorkingDirectory = "NO"\n'
        '      ignoresPersistentStateOnLaunch = "NO"\n      debugDocumentVersioning = "YES"\n'
        '      debugServiceExtension = "internal"\n      allowLocationSimulation = "YES">\n'
        f"{runnable}   </LaunchAction>\n"
        '   <ProfileAction\n      buildConfiguration = "Release"\n      shouldUseLaunchSchemeArgsEnv = "YES"\n'
        '      savedToolIdentifier = ""\n      useCustomWorkingDirectory = "NO"\n'
        f'      debugDocumentVersioning = "YES">\n{runnable}   </ProfileAction>\n'
        '   <AnalyzeAction\n      buildConfiguration = "Debug">\n   </AnalyzeAction>\n'
        '   <ArchiveAction\n      buildConfiguration = "Release"\n      revealArchiveInOrganizer = "YES">\n'
        "   </ArchiveAction>\n</Scheme>\n"
    )


def main() -> None:
    check_paths()
    schemes = PROJECT.parent / "xcshareddata" / "xcschemes"
    files = {PROJECT: generate()}
    files.update({schemes / f"{target}.xcscheme": scheme(target) for target in (IOS, WATCH)})
    if "--check" in sys.argv[1:]:
        stale = [path.name for path, text in files.items() if not path.exists() or path.read_text() != text]
        if stale:
            sys.exit(
                f"SpectoMobile.xcodeproj is out of date ({', '.join(stale)}): "
                "run python3 Scripts/generate-mobile-project.py"
            )
        return
    for path, text in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)


if __name__ == "__main__":
    main()
