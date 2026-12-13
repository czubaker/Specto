import SwiftUI
import UIKit

// MARK: - PlayerBarPlace

/// Whether this window has the Mac's YouTube player bar at its foot, and so where a video goes
/// when it plays away from its page: into the bar's video slot, or into the mini player over the
/// tab bar. The rule is `YouTubePlayerBarPlace`: an iPad window of regular width has the bar.
@MainActor
@Observable
final class PlayerBarPlace {
    static let shared = PlayerBarPlace()

    /// The window shows the bar, and a video put away goes into it.
    private(set) var hasPlayerBar = false

    /// What leaving a playing video's page does in this window, for the bar's slot.
    var leaveBehavior: YouTubeLeaveVideoBehavior {
        YouTubePlayerBarPlace.leaveBehavior(hasPlayerBar: self.hasPlayerBar)
    }

    static func hasPlayerBar(idiom: UIUserInterfaceIdiom, horizontalSizeClass: UserInterfaceSizeClass?) -> Bool {
        YouTubePlayerBarPlace.hasPlayerBar(isPad: idiom == .pad, isRegularWidth: horizontalSizeClass == .regular)
    }

    /// The window's width class changed. A video playing away from its page goes along to the
    /// new place: from the bar into the mini player when the window narrows, and back.
    func update(hasPlayerBar: Bool, player: YouTubePlayerService) {
        guard hasPlayerBar != self.hasPlayerBar else { return }
        self.hasPlayerBar = hasPlayerBar
        player.followPlayerBarPlace(hasPlayerBar: hasPlayerBar)
    }
}

// MARK: - Putting a Video Away

extension YouTubePlayerService {
    /// The video plays away from its page: in the mini player or in the player bar.
    var isAwayFromPage: Bool {
        self.surfaceLocation == .floating || self.surfaceLocation == .playerBar
    }

    /// The video's page was put away while its video is still the player's: the video goes on in
    /// the player bar where this window has one, else in the mini player.
    func putAwayFromPage() {
        switch YouTubePlayerBarPlace.awayLocation(hasPlayerBar: PlayerBarPlace.shared.hasPlayerBar) {
        case .playerBar:
            self.dockInPlayerBar()
        default:
            self.popOutToWindow()
        }
    }

    /// The window gained or lost the bar: a video playing away from its page goes along, from the
    /// bar into the mini player when the window narrows, and back when it widens.
    func followPlayerBarPlace(hasPlayerBar: Bool) {
        switch YouTubePlayerBarPlace.relocation(of: self.surfaceLocation, hasPlayerBar: hasPlayerBar) {
        case .playerBar:
            self.dockInPlayerBar()
        case .floating:
            self.popOutToWindow()
        default:
            break
        }
    }
}

// MARK: - iPad Player Bar

extension View {
    /// The Mac's YouTube player bar at the foot of an iPad window wide enough for it, under every
    /// tab: shown while a video is current or queued, as in the Mac's main window.
    func iPadPlayerBar(isShown: Bool) -> some View {
        self.modifier(IPadPlayerBarModifier(isShown: isShown))
    }
}

// MARK: - IPadPlayerBarModifier

private struct IPadPlayerBarModifier: ViewModifier {
    let isShown: Bool

    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router
    @Bindable private var customization = PlayerBarCustomization.shared

    func body(content: Content) -> some View {
        content.modifier(PlayerBarInsetModifier(isAvailable: self.isShown && self.player.showsMainWindowPlayerBar) {
            YouTubePlayerBar(isDetachedWindow: false)
        })
        // The bar's Queue item shows the Mac's queue panel at the window's trailing edge, above
        // the bar, as the Mac's main window does: only with the bar, which closing the video takes
        // away while `showsQueue` stays set.
        .overlay(alignment: .trailing) {
            if self.isShown, self.player.showsMainWindowPlayerBar, self.player.showsQueue {
                YouTubeQueuePanel()
                    .frame(maxHeight: .infinity)
                    .padding(.top, 12)
                    .padding(.bottom, 76)
                    .padding(.trailing, 16)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(AppAnimation.standard, value: self.player.showsQueue)
        // The Mac's Customize Player Bar sheet, from the bar's gear menu. Its preview and palette
        // are as wide as the Mac's, so it takes the page size and scrolls when held upright.
        .sheet(isPresented: self.$customization.isPresented) {
            ScrollView {
                PlayerBarCustomizationSheet(source: self.customization.source)
            }
            .presentationSizing(.page)
        }
        #if DEBUG
        .task {
            IPadPlayerBarDebugLaunch.openCustomizationIfAsked()
            await IPadPlayerBarDebugLaunch.run(player: self.player, router: self.router)
        }
        #endif
    }
}

// MARK: - PlayerBarSlotPicture

/// The video in the player bar's slot (`YouTubePlayerBarSurfaceSlot`) on the iPad: the video's
/// view at the size it has on its page, shrunk as a picture, as the mini player shows it. At its
/// real small size the web player would lay its page out again, and the picture would blink.
struct PlayerBarSlotPicture: View {
    @State private var geometry = MiniPlayerGeometry.shared

    var body: some View {
        GeometryReader { slot in
            let full = self.geometry.videoSize
            let width = max(slot.size.width, 0)
            let height = max(slot.size.height, 0)
            YouTubeWatchSurfaceView(location: .playerBar)
                .frame(width: full.width, height: full.height)
                .scaleEffect(min(width / full.width, height / full.height))
                .frame(width: width, height: height)
        }
    }
}
