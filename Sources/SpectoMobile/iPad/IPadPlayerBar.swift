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

    /// The top edge of the window's bar on the screen while it is shown, nil without it: for a
    /// page that lays itself out to the screen's edges and has to end above the bar (`ShortsFeed`).
    var barTop: CGFloat?

    /// What leaving a playing video's page does in this window, for the bar's slot.
    var leaveBehavior: YouTubeLeaveVideoBehavior {
        YouTubePlayerBarPlace.leaveBehavior(hasPlayerBar: self.hasPlayerBar)
    }

    /// Whether this window's player bar has `item`, so a video's page leaves that button to the
    /// bar. Never without the bar: a window narrowed out of it gets the page's buttons back.
    func shows(_ item: YouTubePlayerBarItem) -> Bool {
        self.hasPlayerBar
            && !YouTubePlayerBar.leftOutOnIPad.contains(item)
            && SettingsManager.shared.youtubePlayerBar.isOnBar(item)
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
    /// tab and on the video's page: shown while a video is current or queued, as in the Mac's main
    /// window.
    ///
    /// The video's page lies over the tabs, and their bar, so it has one of its own
    /// (`onWatchPage`): the same player's, in the same place.
    func iPadPlayerBar(isShown: Bool, onWatchPage: Bool = false) -> some View {
        self.modifier(IPadPlayerBarModifier(isShown: isShown, onWatchPage: onWatchPage))
    }
}

// MARK: - IPadPlayerBarModifier

private struct IPadPlayerBarModifier: ViewModifier {
    let isShown: Bool
    let onWatchPage: Bool

    /// Not under the video's page, which has a bar of its own.
    private var isFrontmost: Bool {
        self.onWatchPage || !self.router.isWatchPagePresented
    }

    /// The source the sheet edits. Its Player Bar page is always the YouTube bar's, the bar the
    /// iPad shows, which opens it. Its Tabs page edits the tabs of the source on screen, as
    /// the Mac's View → Customize Tabs… does.
    private var customizationSource: AppSource {
        self.customization.page == .tabs && SettingsManager.shared.showsMusic ? .music : self.customization.source
    }

    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router
    @Bindable private var customization = PlayerBarCustomization.shared

    func body(content: Content) -> some View {
        content.modifier(PlayerBarInsetModifier(isAvailable: self.isShown && self.player.showsMainWindowPlayerBar) {
            YouTubePlayerBar(isDetachedWindow: false)
                .environment(\.isIPadPlayerBarOnWatchPage, self.onWatchPage)
                // The whole bar takes touches, the gaps between its controls too, as the Mac's
                // glass does: a tap that misses a control must not reach the page under the bar.
                .background(alignment: .top) {
                    Capsule()
                        .fill(.clear)
                        .contentShape(.capsule)
                        .onTapGesture {}
                        .frame(height: YouTubePlayerBarMetrics.barHeight)
                        .padding(.horizontal, IPadPlayerBarSlotTap.barInset)
                        .accessibilityHidden(true)
                }
                // On the video's page the bar's picture puts the page away, as the drag down
                // does: the video goes into the picture that was tapped.
                .overlay(alignment: .topLeading) {
                    if self.onWatchPage, self.player.currentVideo != nil {
                        IPadPlayerBarSlotTap {
                            self.router.minimizeWatchPage()
                        }
                    }
                }
                // The tour's step for the bar, as the Mac's bar has it (`IPadTour`): the window's
                // own bar, not the video page's copy of it.
                .tourAnchor(.playerBar, arrowEdge: .top, isEnabled: !self.onWatchPage)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .global).minY
                } action: { top in
                    guard !self.onWatchPage else { return }
                    PlayerBarPlace.shared.barTop = top
                }
                .onDisappear {
                    guard !self.onWatchPage else { return }
                    PlayerBarPlace.shared.barTop = nil
                }
        })
        // The bar's Queue item shows the Mac's queue panel at the window's trailing edge, above
        // the bar, as the Mac's main window does: only with the bar, which closing the video takes
        // away while `showsQueue` stays set. Over the video's page, the page's.
        .overlay(alignment: .trailing) {
            if self.isShown, self.player.showsMainWindowPlayerBar, self.player.showsQueue, self.isFrontmost {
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
        // Over the video's page the page presents it, as it does the ad-blocking offer.
        .sheet(isPresented: Binding(
            get: { self.customization.isPresented && self.isFrontmost },
            set: { self.customization.isPresented = $0 }
        )) {
            ScrollView {
                PlayerBarCustomizationSheet(source: self.customizationSource)
            }
            .presentationSizing(.page)
        }
        #if DEBUG
        .task {
            // Once, from the window's own bar.
            guard !self.onWatchPage else { return }
            IPadPlayerBarDebugLaunch.openCustomizationIfAsked()
            await IPadPlayerBarDebugLaunch.run(player: self.player, router: self.router)
        }
        #endif
    }
}

// MARK: - IPadPlayerBarSlotTap

/// The tap on the bar's picture while the video is on its page, where the Mac's slot does nothing
/// (`YouTubePlayerBarSurfaceSlot.canReturnToWatchPage`): it lies over the slot, at the place the
/// bar gives it (`YouTubePlayerBar.leadingSide`).
private struct IPadPlayerBarSlotTap: View {
    /// The bar's capsule from the window's sides (`YouTubePlayerBar`'s own padding).
    static let barInset: CGFloat = 16

    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            Color.clear
                .contentShape(YouTubePlayerBarSurfaceSlot.shape)
        }
        .buttonStyle(.plain)
        .frame(width: YouTubePlayerBarMetrics.surfaceSlotWidth, height: YouTubePlayerBarMetrics.surfaceSlotHeight)
        .padding(.leading, Self.barInset + YouTubePlayerBarMetrics.surfaceSlotInset)
        .padding(.top, (YouTubePlayerBarMetrics.barHeight - YouTubePlayerBarMetrics.surfaceSlotHeight) / 2)
        .accessibilityLabel(String(localized: "Minimize"))
    }
}

// MARK: - PlayerBarSlotPicture

/// The video in the player bar's slot (`YouTubePlayerBarSurfaceSlot`) on the iPad: the video's
/// view at the size it has on its page, shrunk as a picture, as the mini player shows it. At its
/// real small size the web player would lay its page out again, and the picture would blink.
struct PlayerBarSlotPicture: View {
    @State private var geometry = MiniPlayerGeometry.shared
    @Environment(\.isIPadPlayerBarOnWatchPage) private var isOnWatchPage

    var body: some View {
        // One view holds the video at a time: the page's own bar never takes it. The video goes
        // into a bar only as the page goes away, and then it is the window's bar's.
        if self.isOnWatchPage {
            Color.clear
        } else {
            self.picture
        }
    }

    private var picture: some View {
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

// MARK: - On the Video's Page

extension EnvironmentValues {
    /// The bar is the video page's own, over the window's (`iPadPlayerBar(isShown:onWatchPage:)`).
    @Entry var isIPadPlayerBarOnWatchPage = false
}
