import Observation
import SwiftUI
import UIKit

// MARK: - WatchPage

/// What lies over the tabs while a video's page is open (`AppRouter.watchedVideo`): the video's
/// page, or for a song its Now Playing page.
///
/// One of these lives for as long as the page is up. What is inside is replaced when another
/// video is opened from it or the player moves on, so pages never stack: putting the page
/// away always shows what was there before the first video.
///
/// The page covers the whole screen and is see-through around its content: put away, its video
/// shrinks into the mini player on the tabs underneath while the rest of it fades, and opened
/// from the mini player it grows out of it the same way (`WatchPageDrag`, `MiniPlayerMorph`).
struct WatchPage: View {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player

    @State private var fullScreen = YouTubeVideoWindowController.shared
    @State private var adBlockingOffer = AdBlockingOffer.shared
    @State private var videoActions = YouTubeVideoActions.shared
    @State private var pageChoice = PlayerPageChoice.shared
    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var drag: WatchPageDrag
    /// How many pages this one has shown, so that each new one lies over the one it replaces.
    @State private var pageNumber = 0.0

    /// The page fades in under the top bar, which stands where the tabs have it (`hasEntered`).
    private let fadesIn: Bool
    @State private var hasEntered: Bool

    /// `growsFromMiniPlayer`: the page was opened from the mini player, and is there at once,
    /// with its video on the mini player's picture.
    init(growsFromMiniPlayer: Bool) {
        self._drag = State(initialValue: WatchPageDrag(arrives: growsFromMiniPlayer))
        // In a wide iPad window the page doesn't slide up from below: the window's top bar and
        // its player bar are on it, in their places (`AppRouter.open(video:)`).
        let fadesIn = !growsFromMiniPlayer && PlayerBarPlace.shared.hasPlayerBar
        self.fadesIn = fadesIn
        self._hasEntered = State(initialValue: !fadesIn)
    }

    /// The page is up, but the video is still the mini player's (or the iPad's player bar's):
    /// nothing of the page shows until its own player has the video, so the picture is never
    /// drawn twice or not at all.
    private var isStillInMiniPlayer: Bool {
        self.drag.isAwaitingVideo && self.player.isAwayFromPage
    }

    /// What is shown: which video, on which of its two pages.
    private var pageKey: String? {
        guard let videoId = self.router.watchedVideo?.videoId else { return nil }
        return "\(videoId) \(self.pageChoice.page(for: videoId))"
    }

    var body: some View {
        ZStack {
            if let video = self.router.watchedVideo {
                // A page gives way to the next in place, when the viewer switches between a
                // video's two pages and when the player moves on to another video: what plays
                // goes on, and what is around it fades over to the new.
                Group {
                    switch self.pageChoice.page(for: video.videoId) {
                    case .music:
                        MusicNowPlayingScreen(video: video)
                    case .video:
                        WatchScreen(video: video)
                    }
                }
                .id(self.pageKey)
                .zIndex(self.pageNumber)
                .transition(.pageOverPage)
            }
        }
        .animation(.smooth(duration: PageOverPage.duration), value: self.pageKey)
        .onChange(of: self.pageKey) {
            self.pageNumber += 1
        }
        .opacity(self.hasEntered ? 1 : 0)
        // On an iPad wide enough, the window's top bar is over the page, as the Mac's toolbar is.
        .iPadWatchPageTopBar()
        .onAppear {
            guard self.fadesIn else { return }
            withAnimation(.smooth(duration: PageOverPage.duration)) {
                self.hasEntered = true
            }
        }
        // On an iPad wide enough, the Mac's player bar stays at the foot of the video's page, as in
        // the Mac's main window: the tabs' bar is under this page.
        .iPadPlayerBar(isShown: self.playerBarPlace.hasPlayerBar, onWatchPage: true)
        // Gone the moment its video is the mini player's; the cover itself follows.
        .opacity(self.drag.hasLanded || self.isStillInMiniPlayer ? 0 : 1)
        .onChange(of: self.player.surfaceLocation, initial: true) { _, location in
            // The page's player took the video (`WatchScreen`, `MusicNowPlayingScreen`).
            if location == .inline {
                self.drag.arrive()
            }
        }
        .task {
            // Should the video not come over (it ended, another took its place), the page
            // comes up all the same.
            try? await Task.sleep(for: .milliseconds(400))
            self.drag.arrive()
        }
        .onAppear {
            self.drag.land = { [router, player] in
                // In one step, so it is one frame on screen: the video's view moves from the
                // page, shrunk onto the mini player's picture, into the mini player itself (on
                // a wide iPad, the player bar's), and the page is gone without a move of its own.
                player.activeInlineVideoId = nil
                player.putAwayFromPage()
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    router.isWatchPagePresented = false
                }
            }
        }
        .onChange(of: self.router.minimizeRequests) {
            self.drag.minimize()
        }
        .environment(self.drag)
        // What the page's own buttons say back (saved to Watch Later, added to a playlist):
        // the root view's banner is underneath this page.
        .overlay(alignment: .top) {
            if let toast = self.videoActions.toast {
                ToastBanner(toast: toast)
            }
        }
        .animation(.snappy, value: self.videoActions.toast)
        .presentationBackground(.clear)
        .fullScreenCover(isPresented: Binding(
            get: { self.fullScreen.isFullScreen },
            set: { self.fullScreen.setFullScreen($0, for: self.player) }
        )) {
            FullScreenVideoView()
        }
        .sheet(isPresented: self.$adBlockingOffer.isPresented) {
            AdBlockingOfferSheet()
        }
        .onDisappear {
            // The full screen player covering this page is not the page going away.
            guard !self.router.isWatchPagePresented else { return }
            // Put away: the video goes on in the mini player (on a wide iPad, the player bar),
            // whether it plays, waits or never started. Closing it is the mini player's button.
            self.player.activeInlineVideoId = nil
            self.player.putAwayFromPage()
        }
    }
}

// MARK: - WatchPageDrag

/// The video's page between up and put away into the mini player: put away by dragging the
/// video down or by the Minimize button, and brought up out of the mini player by a tap on it.
///
/// A sheet has a drag built in, but it draws the page as a card with round corners that cut into
/// the video, its drag starts only where nothing else listens for touches (over the video that
/// left the buttons), and it takes the page off the bottom of the screen. Here the page follows
/// the finger itself: anywhere on the video, with the controls shown or not, whether or not the
/// video ever loaded, and its video goes to where the mini player shows it.
@MainActor
@Observable
final class WatchPageDrag {
    /// 0 with the page up, 1 with its video on the mini player's picture.
    private(set) var progress: CGFloat

    /// The video has been handed to the mini player; what is left of the page is not shown.
    private(set) var hasLanded = false

    /// The page came up out of the mini player and has not started to grow yet.
    private(set) var isAwaitingVideo: Bool

    /// From coming up out of the mini player until the video is in its place on the page.
    private(set) var isArriving: Bool

    /// The video is somewhere between its page and the mini player, so it is the picture alone.
    var isMoving: Bool {
        self.progress > 0 || self.isArriving
    }

    /// Hands the video to the mini player and takes the page away.
    @ObservationIgnored var land: () -> Void = {}

    /// Decided at the first movement: a drag that starts sideways or upwards is something
    /// else's (the time line, a swipe up to full screen) and stays so until it ends.
    @ObservationIgnored private var isDraggingPage: Bool?
    @ObservationIgnored private var isLanding = false

    /// `arrives`: the page starts with its video on the mini player's picture and grows from
    /// there (`arrive`), rather than starting up.
    init(arrives: Bool = false) {
        self.progress = arrives ? 1 : 0
        self.isAwaitingVideo = arrives
        self.isArriving = arrives
    }

    /// `-SpectoSlowPage <times>` (DEBUG): the way up and the way down run that many times slower,
    /// after standing still at their start for a fifth of a second for each time, so that a
    /// screenshot catches the first frame and the frames on the way. 1 without the argument.
    private static var checkSlowdown: Double {
        #if DEBUG
            max(1, UserDefaults.standard.double(forKey: "SpectoSlowPage"))
        #else
            1
        #endif
    }

    private static func slowedForCheck(_ animation: Animation) -> Animation {
        let times = Self.checkSlowdown
        return times > 1 ? animation.delay(0.2 * times) : animation
    }

    /// The way up out of the mini player. Does nothing for a page that did not start there.
    func arrive() {
        guard self.isAwaitingVideo else { return }
        self.isAwaitingVideo = false
        #if DEBUG
            IPadPlayerBarDebugLaunch.note(
                "page arrives: landing \(self.isLanding), progress \(self.progress), picture \(MiniPlayerGeometry.shared.pictureFrame)"
            )
        #endif
        guard !self.isLanding else {
            self.isArriving = false
            return
        }
        let wait = Self.arrivalWait
        guard wait > .zero else {
            self.rise()
            return
        }
        Task {
            try? await Task.sleep(for: wait)
            guard !self.isLanding else {
                self.isArriving = false
                return
            }
            self.rise()
        }
    }

    /// How long the page stands on the mini player's picture, drawn, before it grows. In a wide
    /// iPad window the page's content is first drawn in the update that shows it, and growing
    /// begun in that same update left it nothing to grow from: the page was there whole at once
    /// (seen slowed on an iPad, 2026-12-14). Two frames there; none elsewhere, as before.
    /// `-SpectoArrivalWait <milliseconds>` (DEBUG) sets it, 0 for none.
    private static var arrivalWait: Duration {
        #if DEBUG
            if let asked = UserDefaults.standard.string(forKey: "SpectoArrivalWait"), let milliseconds = Double(asked) {
                return .milliseconds(max(0, milliseconds))
            }
        #endif
        return PlayerBarPlace.shared.hasPlayerBar ? .milliseconds(34) : .zero
    }

    private func rise() {
        #if DEBUG
            IPadPlayerBarDebugLaunch.note("page rises: progress \(self.progress)")
        #endif
        // No bounce: past its place the video would be wider than the screen.
        withAnimation(Self.slowedForCheck(.smooth(duration: 0.38 * Self.checkSlowdown))) {
            self.progress = 0
        } completion: {
            self.isArriving = false
            #if DEBUG
                IPadPlayerBarDebugLaunch.note("page arrived: picture \(MiniPlayerGeometry.shared.pictureFrame)")
            #endif
        }
    }

    /// `travel` is how far the finger has to go for the whole way.
    func changed(_ value: DragGesture.Value, travel: CGFloat) {
        guard !self.isLanding, !self.isArriving else { return }
        if self.isDraggingPage == nil {
            let (dx, dy) = (value.translation.width, value.translation.height)
            self.isDraggingPage = dy > 0 && abs(dy) > abs(dx) * 1.2
        }
        guard self.isDraggingPage == true, travel > 0 else { return }
        self.progress = min(max(value.translation.height / travel, 0), 1)
    }

    func ended(_ value: DragGesture.Value, travel: CGFloat) {
        defer { self.isDraggingPage = nil }
        guard self.isDraggingPage == true, !self.isLanding, !self.isArriving, travel > 0 else { return }
        let goesAway = self.progress > 0.28 || value.predictedEndTranslation.height > travel * 0.6
        guard goesAway else {
            withAnimation(.spring(duration: 0.32, bounce: 0.15)) {
                self.progress = 0
            }
            return
        }
        self.finish()
    }

    /// The whole way without a drag: the Minimize button, a link to another page.
    func minimize() {
        guard !self.isLanding else { return }
        self.finish()
    }

    private func finish() {
        self.isLanding = true
        #if DEBUG
            IPadPlayerBarDebugLaunch.note("page goes away: progress \(self.progress)")
        #endif
        withAnimation(Self.slowedForCheck(.spring(duration: 0.4 * Self.checkSlowdown, bounce: 0.12))) {
            self.progress = 1
        } completion: {
            #if DEBUG
                IPadPlayerBarDebugLaunch.note("page went away")
            #endif
            self.hasLanded = true
            self.land()
        }
    }
}

// MARK: - MiniPlayerGeometry

/// Where the mini player's picture is, for the page whose video goes into it.
@MainActor
@Observable
final class MiniPlayerGeometry {
    static let shared = MiniPlayerGeometry()

    /// The size the video's view has on its page. The mini player gives the view the same size
    /// and shrinks it as a picture, so the view arrives laid out as it left.
    var videoSize = CGSize(width: 320, height: 180)

    /// The views that stand where a mini player shows its picture (`MiniPlayerPictureMark`).
    @ObservationIgnored private let marks = NSHashTable<UIView>.weakObjects()

    /// The picture's place on the screen right now; empty while there is no mini player.
    ///
    /// Asked of the view itself each time. SwiftUI reports a view's place only when its own
    /// layout changes, and the tab bar moves the mini player on its own when it folds to Home
    /// and Search with the mini player between them: the last report was then of a place half
    /// way there, and the video landed beside the picture.
    var pictureFrame: CGRect {
        for mark in self.marks.allObjects where mark.window != nil && !mark.isHiddenOnScreen {
            let frame = mark.convert(mark.bounds, to: nil)
            if frame.width > 1, frame.height > 1 {
                return frame
            }
        }
        return .zero
    }

    func add(mark: UIView) {
        self.marks.add(mark)
    }
}

private extension UIView {
    /// This view or one it is in is hidden.
    var isHiddenOnScreen: Bool {
        var view: UIView? = self
        while let current = view {
            if current.isHidden {
                return true
            }
            view = current.superview
        }
        return false
    }
}

// MARK: - MiniPlayerPictureMark

/// Stands where the mini player shows its picture, so the place can be asked of it
/// (`MiniPlayerGeometry.pictureFrame`).
struct MiniPlayerPictureMark: UIViewRepresentable {
    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        MiniPlayerGeometry.shared.add(mark: view)
        return view
    }

    func updateUIView(_: UIView, context _: Context) {}
}

// MARK: - MiniPlayerMorph

/// How far a picture on the page (the video, a song's cover) is on its way into the mini
/// player: how small it is and how far it has moved from its place on the page.
struct MiniPlayerMorph {
    /// 0 on the page, 1 on the mini player's picture. A move that springs goes a little past
    /// either end.
    var progress: CGFloat
    /// The finger's way for the whole move.
    let travel: CGFloat
    /// There is no mini player on screen to go into, so the page slides down whole.
    let slidesWhole: Bool

    private let endScale: CGFloat
    private let endOffset: CGSize

    /// For what stays in its place while the page goes (the iPad's top bar): it fades as the
    /// page's text does, and stays while the page slides down whole. `target` in the screen's
    /// coordinates.
    init(progress: CGFloat, target: CGRect) {
        self.progress = progress
        self.endScale = 1
        self.endOffset = .zero
        self.travel = 1
        self.slidesWhole = target.width <= 1 || target.height <= 1
    }

    /// `source` and `target` in the screen's coordinates; `screenHeight` for the slide.
    init(progress: CGFloat, source: CGRect, target: CGRect, screenHeight: CGFloat) {
        self.progress = progress
        guard source.width > 1, source.height > 1, target.width > 1, target.height > 1 else {
            self.endScale = 1
            self.endOffset = .zero
            self.travel = max(screenHeight, 1)
            self.slidesWhole = true
            return
        }
        let endScale = min(target.width / source.width, target.height / source.height)
        let endOrigin = CGPoint(
            x: target.midX - source.width * endScale / 2,
            y: target.midY - source.height * endScale / 2
        )
        self.endScale = endScale
        self.endOffset = CGSize(width: endOrigin.x - source.minX, height: endOrigin.y - source.minY)
        self.travel = max(endOrigin.y - source.minY, 120)
        self.slidesWhole = false
    }

    /// Against the picture's own top left corner.
    var scale: CGFloat {
        1 + (self.endScale - 1) * self.progress
    }

    var offset: CGSize {
        CGSize(width: self.endOffset.width * self.progress, height: self.endOffset.height * self.progress)
    }

    /// How see-through what stays behind (the page's text, its background) is by now: gone
    /// before the picture is half way, so the tabs show under it for most of the move.
    var remainderOpacity: CGFloat {
        self.slidesWhole ? 1 : 1 - min(1, max(0, self.progress * 2.2))
    }

    /// The same for the black the video stands on, which goes first and comes back last: it
    /// is a hole in the page once the video has left it.
    var standOpacity: CGFloat {
        self.slidesWhole ? 1 : 1 - min(1, max(0, self.progress * 3))
    }

    /// The mini player's picture has round corners; the picture grows them on its way.
    func rounding(atRest: CGFloat = 0, landed: CGFloat = 6) -> CGFloat {
        guard !self.slidesWhole, self.scale > 0 else { return atRest }
        return max(0, atRest + (landed - atRest) * self.progress) / self.scale
    }
}

// MARK: - AlongTheWay

/// Draws something anew for every step of the move.
///
/// Dragged, the page is drawn for every position of the finger. Let go, or sent by a button,
/// the rest of the way is an animation, and of an animation SwiftUI works out only the two ends
/// and blends what it drew there: the page's text would be half there with the video half way,
/// where under the finger it is long gone. This takes the animation's own steps instead, so the
/// move looks the same whoever makes it.
private struct AlongTheWay: ViewModifier, Animatable {
    /// What of the page this draws.
    enum Part {
        /// The picture's place and size.
        case move
        /// The picture's corners; `atRest` is their radius on the page.
        case rounding(atRest: CGFloat)
        /// The picture's shadow on the page.
        case shadow
        /// What the picture leaves behind.
        case remainder
        /// The black the video stands on.
        case stand
    }

    var morph: MiniPlayerMorph
    let part: Part

    nonisolated var animatableData: CGFloat {
        get { self.morph.progress }
        set { self.morph.progress = newValue }
    }

    func body(content: Content) -> some View {
        let morph = self.morph
        switch self.part {
        case .move:
            content
                .scaleEffect(morph.slidesWhole ? 1 : morph.scale, anchor: .topLeading)
                .offset(morph.slidesWhole ? .zero : morph.offset)
        case let .rounding(atRest):
            content.clipShape(.rect(cornerRadius: morph.rounding(atRest: atRest)))
        case .shadow:
            content.shadow(color: .black.opacity(0.45 * morph.remainderOpacity), radius: 24, y: 12)
        case .remainder:
            content.opacity(morph.remainderOpacity)
        case .stand:
            content.opacity(morph.standOpacity)
        }
    }
}

extension View {
    /// The picture that goes into the mini player: smaller and further by the step.
    func movesIntoMiniPlayer(_ morph: MiniPlayerMorph) -> some View {
        self.modifier(AlongTheWay(morph: morph, part: .move))
    }

    /// The picture's corners, rounder by the step.
    func roundsIntoMiniPlayer(_ morph: MiniPlayerMorph, atRest: CGFloat = 0) -> some View {
        self.modifier(AlongTheWay(morph: morph, part: .rounding(atRest: atRest)))
    }

    /// The shadow a picture casts on its page, gone with the page.
    func shadowOnPage(_ morph: MiniPlayerMorph) -> some View {
        self.modifier(AlongTheWay(morph: morph, part: .shadow))
    }

    /// What stays behind when the picture goes: fades by the step.
    func staysBehind(_ morph: MiniPlayerMorph) -> some View {
        self.modifier(AlongTheWay(morph: morph, part: .remainder))
    }

    /// The black the video stands on: fades by the step, ahead of the rest.
    func standsUnderVideo(_ morph: MiniPlayerMorph) -> some View {
        self.modifier(AlongTheWay(morph: morph, part: .stand))
    }

    /// Lets this part of the video's page be dragged down to put the page away. Not while
    /// `isEnabled` is false: on a page that scrolls, away from its top, the drag scrolls.
    func dragsWatchPageDown(travel: CGFloat, isEnabled: Bool = true) -> some View {
        self.modifier(WatchPageDragGesture(travel: travel, isEnabled: isEnabled))
    }
}

// MARK: - WatchPageDragGesture

private struct WatchPageDragGesture: ViewModifier {
    @Environment(WatchPageDrag.self) private var drag

    let travel: CGFloat
    let isEnabled: Bool

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            // Measured against the screen: the picture moves under the finger.
            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .onChanged { self.drag.changed($0, travel: self.travel) }
                .onEnded { self.drag.ended($0, travel: self.travel) },
            including: self.isEnabled ? .all : .subviews
        )
    }
}
