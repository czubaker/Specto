import SwiftUI
import UIKit

// MARK: - TabSlide

/// Slides the tabs' screens past each other when the tab changes, the way pages turn: the one on
/// screen leaves to one side while the other comes in from the opposite one.
///
/// A `TabView` only swaps its screens. Underneath it is a `UITabBarController`, which tells its
/// delegate that one screen is about to take another's place. `TabSlideDelegate` stands in
/// front of SwiftUI, which is that delegate, hears that one message, and passes everything else
/// on. This view only finds the tab bar controller: it stands in a tab's screen, so the
/// controller is one of its parents.
struct TabSlide: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Probe {
        Probe()
    }

    func updateUIViewController(_ probe: Probe, context _: Context) {
        probe.install()
    }

    final class Probe: UIViewController {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            self.install()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            self.install()
        }

        func install() {
            guard let tabs = self.tabBarController else { return }
            TabBarMotion.controller = tabs
            TabSlideDelegate.install(on: tabs)
        }
    }
}

// MARK: - TabSlideFromOutside

/// `TabSlide` for an iPad, standing beside the tabs and not in one of their screens. There the
/// screens don't slide: one fades into the other (`TabSlideDelegate`).
///
/// An iPad puts its tab bar into the row of the screen's own buttons, as long as the screen is
/// a navigation stack and nothing else. With `TabSlide`'s view controller beside the stack it
/// is something else, and the buttons got a row of their own under the bar. So here the tab
/// bar controller is looked for from the window, by a plain view.
struct TabSlideFromOutside: UIViewRepresentable {
    /// The tab on screen. A change of it is a moment to look again: SwiftUI may have put its
    /// own delegate back.
    let selection: AppTab

    func makeUIView(context _: Context) -> Finder {
        Finder()
    }

    func updateUIView(_ finder: Finder, context _: Context) {
        finder.install()
    }

    final class Finder: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            self.install()
            // The tabs may come into the window a moment after this view.
            Task { @MainActor [weak self] in
                self?.install()
            }
        }

        func install() {
            guard let tabs = Self.tabBarController(under: self.window?.rootViewController) else { return }
            TabSlideDelegate.install(on: tabs)
        }

        private static func tabBarController(under controller: UIViewController?) -> UITabBarController? {
            guard let controller else { return nil }
            if let tabs = controller as? UITabBarController {
                return tabs
            }
            for child in controller.children {
                if let tabs = self.tabBarController(under: child) {
                    return tabs
                }
            }
            return nil
        }
    }
}

// MARK: - TabBarMotion

/// What the tab bar itself does in a move and not in a jump.
@MainActor
enum TabBarMotion {
    /// The tab bar controller the tabs are in, once one of their screens has found it
    /// (`TabSlide`). It is the window's to keep, so it is only pointed at.
    fileprivate(set) static var controller: UITabBarController? {
        get { self.pointer.controller }
        set { self.pointer.controller = newValue }
    }

    private struct Pointer {
        weak var controller: UITabBarController?
    }

    private static var pointer = Pointer()

    private static let settleKey = "tabBarSettle"

    /// Where a layer stands in its parent.
    private struct Place {
        let position: CGPoint
        let size: CGSize
    }

    /// Makes a change that puts the mini player over the tab bar, or takes it away, and has
    /// the bar answer it in a move.
    ///
    /// The bar then has a new width to take: wider, to stand under the mini player, or back to
    /// the width of its tabs. On its own it takes it in one frame, also when it is laid out
    /// inside an animation. So the change is made and carried through to the bar at once, and
    /// every part of the bar that came out somewhere else is then moved there from where it
    /// was.
    static func settle(after change: () -> Void) {
        guard let tabs = self.controller, let window = tabs.view.window, !UIAccessibility.isReduceMotionEnabled else {
            change()
            return
        }
        let bar = Self.barLayers(of: tabs)
        var before: [ObjectIdentifier: Place] = [:]
        for layer in bar {
            Self.each(layer) { before[ObjectIdentifier($0)] = Place(position: $0.position, size: $0.bounds.size) }
        }

        change()
        // SwiftUI hands its changes on when its view is laid out; then the bar lays itself out.
        window.rootViewController?.view.setNeedsLayout()
        window.layoutIfNeeded()
        tabs.view.layoutIfNeeded()

        for layer in Self.barLayers(of: tabs) {
            Self.each(layer) { layer in
                guard let was = before[ObjectIdentifier(layer)] else { return }
                let move = CGPoint(x: was.position.x - layer.position.x, y: was.position.y - layer.position.y)
                if abs(move.x) > 0.5 || abs(move.y) > 0.5 {
                    Self.lay(over: layer, keyPath: "position", from: NSValue(cgPoint: move), to: NSValue(cgPoint: .zero))
                }
                let growth = CGSize(width: was.size.width - layer.bounds.width, height: was.size.height - layer.bounds.height)
                if abs(growth.width) > 0.5 || abs(growth.height) > 0.5 {
                    Self.lay(over: layer, keyPath: "bounds.size", from: NSValue(cgSize: growth), to: NSValue(cgSize: .zero))
                }
            }
        }
    }

    /// The layers of everything in the tab bar controller but the tabs' screens.
    private static func barLayers(of tabs: UITabBarController) -> [CALayer] {
        let screen = tabs.selectedViewController?.viewIfLoaded
        return tabs.view.subviews.filter { screen?.isDescendant(of: $0) != true }.map(\.layer)
    }

    private static func each(_ layer: CALayer, _ visit: (CALayer) -> Void) {
        visit(layer)
        for sublayer in layer.sublayers ?? [] {
            self.each(sublayer, visit)
        }
    }

    /// A move laid over where the layer is, running out to nothing: the layer starts where it
    /// was and ends where it is.
    private static func lay(over layer: CALayer, keyPath: String, from: NSValue, to: NSValue) {
        let move = CASpringAnimation(perceptualDuration: 0.45, bounce: 0)
        move.keyPath = keyPath
        move.fromValue = from
        move.toValue = to
        move.isAdditive = true
        move.duration = move.settlingDuration
        layer.add(move, forKey: "\(Self.settleKey).\(keyPath)")
    }
}

// MARK: - TabSlideDelegate

/// A tab bar controller's delegate in SwiftUI's place: it slides the screens when one takes
/// another's (on an iPad, fades one into the other), and leaves every question to SwiftUI,
/// whose delegate it keeps.
///
/// The system has a way of its own to animate a change of tab, and it is not used: for as long
/// as such a change runs the tab bar hears no taps, so a quick second tap on Search, which
/// brings up the keyboard, would be lost. Here the change itself stays instant. What moves is
/// a picture of the screen that left and, beside it, the new screen, which is in its place and
/// takes taps from the first moment.
final class TabSlideDelegate: NSObject, UITabBarControllerDelegate {
    private static var holderKey: UInt8 = 0
    private static let slideKey = "tabSlide"

    // swiftformat:disable modifierOrder
    /// SwiftUI's own delegate, which still hears everything.
    nonisolated(unsafe) private weak var original: (any NSObjectProtocol)?
    // swiftformat:enable modifierOrder

    /// How one screen takes another's place.
    private enum Change {
        /// An iPhone's: the screens move past each other as one strip.
        case slide(fromTheRight: Bool)
        /// An iPad's: the screen that left fades over the new one. Its screens share a row with
        /// the tab bar, their own buttons left and right of it and the same on every tab.
        /// Sliding, those went across the row and under the bar; fading, what is the same on
        /// both screens stays where it is. It also fits tabs listed in a sidebar, which have
        /// no left and right of each other.
        case dissolve
    }

    /// A change that waits for the new screen to take its place.
    private struct Waiting {
        let picture: UIView
        weak var screen: UIViewController?
        let change: Change
    }

    private var waiting: Waiting?
    /// The picture of what left, over the tabs' place and then on its way out.
    private var picture: UIView?
    /// The screen that is on its way in.
    private weak var arriving: UIView?

    private init(original: (any NSObjectProtocol)?) {
        self.original = original
    }

    static func install(on tabs: UITabBarController) {
        // SwiftUI may put its own delegate back; then a new one goes in front of it again.
        guard !(tabs.delegate is TabSlideDelegate) else { return }
        let delegate = TabSlideDelegate(original: tabs.delegate)
        objc_setAssociatedObject(tabs, &Self.holderKey, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        tabs.delegate = delegate
    }

    override nonisolated func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || self.original?.responds(to: selector) == true
    }

    override nonisolated func forwardingTarget(for _: Selector!) -> Any? {
        self.original
    }

    /// Asked just before one screen takes another's place. The answer is always "no animation
    /// of the system's"; the question is only the moment to take the picture.
    func tabBarController(
        _ tabBarController: UITabBarController,
        animationControllerForTransitionFrom fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        self.beginSlide(from: fromVC, to: toVC, in: tabBarController)
        return nil
    }

    /// Told once a tap has changed the tab, or fallen on the tab already open: by now the new
    /// screen is in its place.
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        self.runSlide()
        (self.original as? any UITabBarControllerDelegate)?
            .tabBarController?(tabBarController, didSelectTab: selectedTab, previousTab: previousTab)
    }

    // MARK: The slide

    private func beginSlide(from: UIViewController, to: UIViewController, in tabs: UITabBarController) {
        guard !UIAccessibility.isReduceMotionEnabled,
              let fromPlace = Self.place(of: from, in: tabs),
              let toPlace = Self.place(of: to, in: tabs),
              fromPlace != toPlace,
              let leaving = from.viewIfLoaded,
              leaving.window != nil,
              let stage = Self.stage(of: leaving, in: tabs),
              let ground = stage.superview,
              // As the tabs' place looks this instant, also in the middle of an earlier slide,
              // which then ends unseen under the picture.
              let picture = stage.snapshotView(afterScreenUpdates: false)
        else {
            self.endSlide()
            return
        }
        self.endSlide()

        // Over the tabs' place until the new screen is in it, so the swap itself is never seen.
        // Beside that place and not in it: the place is cleared of everything at the swap.
        picture.frame = stage.frame
        picture.isUserInteractionEnabled = false
        ground.insertSubview(picture, aboveSubview: stage)
        self.picture = picture

        let readsRightToLeft = tabs.view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let change: Change = tabs.traitCollection.userInterfaceIdiom == .phone
            ? .slide(fromTheRight: (toPlace > fromPlace) != readsRightToLeft)
            : .dissolve
        self.waiting = Waiting(picture: picture, screen: to, change: change)
        // A change of tab that no tap began ends without the word that the new screen is in.
        Task { @MainActor [weak self] in
            self?.runSlide(of: picture)
        }
    }

    private func runSlide(of expected: UIView? = nil) {
        guard let waiting = self.waiting, expected == nil || expected === waiting.picture else { return }
        self.waiting = nil
        let picture = waiting.picture
        guard picture.window != nil, let arriving = waiting.screen?.viewIfLoaded, arriving.window != nil else {
            self.endSlide()
            return
        }

        guard case let .slide(fromTheRight) = waiting.change else {
            self.dissolve(picture)
            return
        }
        let shift = picture.bounds.width * (fromTheRight ? 1 : -1)
        // Both move as one strip, a screen's width, without a bounce. The move is laid over
        // where the views are, so the new screen is in its place all along: it takes taps at
        // once, and nothing that lays it out meanwhile can leave it somewhere else.
        let slide = CASpringAnimation(perceptualDuration: 0.38, bounce: 0)
        slide.keyPath = "transform.translation.x"
        slide.fromValue = shift
        slide.toValue = 0
        slide.isAdditive = true
        slide.duration = slide.settlingDuration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.picture === picture else { return }
                self.endSlide()
            }
        }
        picture.transform = CGAffineTransform(translationX: -shift, y: 0)
        picture.layer.add(slide, forKey: Self.slideKey)
        arriving.layer.add(slide, forKey: Self.slideKey)
        CATransaction.commit()
        self.arriving = arriving
    }

    /// Fades the picture of the screen that left, over the new screen in its place.
    private func dissolve(_ picture: UIView) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.28
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.picture === picture else { return }
                self.endSlide()
            }
        }
        picture.layer.opacity = 0
        picture.layer.add(fade, forKey: Self.slideKey)
        CATransaction.commit()
    }

    private func endSlide() {
        self.waiting = nil
        self.picture?.removeFromSuperview()
        self.picture = nil
        self.arriving?.layer.removeAnimation(forKey: Self.slideKey)
        self.arriving = nil
    }

    /// The view the tabs' screens stand in, one at a time: the highest one over a screen that
    /// doesn't hold the tab bar as well.
    private static func stage(of screen: UIView, in tabs: UITabBarController) -> UIView? {
        var stage: UIView?
        var next = screen.superview
        while let view = next, view !== tabs.view, !tabs.tabBar.isDescendant(of: view) {
            stage = view
            next = view.superview
        }
        return stage
    }

    /// Where a screen stands in the row of tabs. SwiftUI gives the controller tabs and no
    /// list of screens, so a screen is found by its tab. Not by asking every tab for its
    /// screen: a tab that was never opened would make one just to answer.
    private static func place(of screen: UIViewController, in tabs: UITabBarController) -> Int? {
        if let place = tabs.viewControllers?.firstIndex(of: screen) {
            return place
        }
        guard let tab = screen.tab else { return nil }
        return tabs.tabs.firstIndex(of: tab)
    }
}
