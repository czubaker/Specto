import AppKit
import SwiftUI

// MARK: - NavigationSwipeTracker

/// Recognizes the trackpad's two-finger "swipe between pages" gesture as a
/// request to go back (fingers moving right) or forward (left), and reports
/// how far along it is for the indicator.
///
/// Fed with scroll phases and deltas normalized so a positive `dx` means the
/// fingers moved right, whatever the natural scrolling setting.
struct NavigationSwipeTracker: Equatable {
    /// Horizontal finger travel, in points, that completes the swipe.
    static let completionDistance: CGFloat = 140

    /// Travel before the gesture's direction is decided, so a vertical scroll
    /// that starts with a little sideways motion isn't taken for a swipe.
    static let decisionSlop: CGFloat = 8

    enum Phase {
        case began
        case changed
        case ended
        case cancelled
    }

    enum Direction: Equatable {
        /// Fingers moving right, as in a browser.
        case back
        /// Fingers moving left.
        case forward
    }

    enum Outcome: Equatable {
        /// Not a page swipe: the event belongs to the content.
        case passThrough
        /// A swipe in progress: the event is consumed.
        case tracking(Direction, progress: CGFloat)
        /// The swipe ended past the completion distance: go that way.
        case completed(Direction)
        /// The swipe fell short or was abandoned.
        case cancelled
    }

    private enum State: Equatable {
        case idle
        case deciding(dx: CGFloat, dy: CGFloat)
        /// `offset` is the travel in the swipe's direction.
        case tracking(Direction, offset: CGFloat)
        case rejected
    }

    private var state: State = .idle

    var isTracking: Bool {
        if case .tracking = self.state {
            return true
        }
        return false
    }

    /// The direction of the swipe being tracked.
    var direction: Direction? {
        if case let .tracking(direction, _) = self.state {
            return direction
        }
        return nil
    }

    /// Whether the current gesture's direction is still undecided, the only
    /// time `handle` reads `canGoBack` and `canGoForward` after `.began`.
    var isDeciding: Bool {
        if case .deciding = self.state {
            return true
        }
        return false
    }

    /// - Parameters:
    ///   - canGoBack: whether this swipe may go back right now: there is a
    ///     page to return to and no horizontal scroller under the pointer that
    ///     still has room to scroll the way the swipe moves it.
    ///   - canGoForward: the same for going forward to a page Back left.
    mutating func handle(_ phase: Phase, dx: CGFloat, dy: CGFloat, canGoBack: Bool, canGoForward: Bool = false) -> Outcome {
        switch phase {
        case .began:
            self.state = .deciding(dx: 0, dy: 0)
            return self.accumulate(dx: dx, dy: dy, canGoBack: canGoBack, canGoForward: canGoForward)
        case .changed:
            return self.accumulate(dx: dx, dy: dy, canGoBack: canGoBack, canGoForward: canGoForward)
        case .ended:
            defer { self.state = .idle }
            if case let .tracking(direction, offset) = self.state {
                return offset >= Self.completionDistance ? .completed(direction) : .cancelled
            }
            return .passThrough
        case .cancelled:
            defer { self.state = .idle }
            return self.isTracking ? .cancelled : .passThrough
        }
    }

    static func progress(forOffset offset: CGFloat) -> CGFloat {
        min(max(offset / self.completionDistance, 0), 1)
    }

    /// Whether a scroll view can still scroll horizontally toward an edge.
    ///
    /// SwiftUI scrolls a full-width shelf under the sidebar by insetting its
    /// clip view, so the range starts at the inset leading edge rather than at
    /// the document's. A vertical page's insets are on the scroll view, not
    /// the clip view, so its range stays empty.
    static func hasHorizontalScrollRoom(
        visible: CGRect,
        document: CGRect,
        clipInsets: NSEdgeInsets,
        towardLeadingEdge: Bool
    ) -> Bool {
        let minOriginX = document.minX - clipInsets.left
        let maxOriginX = max(minOriginX, document.maxX + clipInsets.right - visible.width)
        guard maxOriginX - minOriginX > 1 else { return false }
        return towardLeadingEdge
            ? visible.minX > minOriginX + 1
            : visible.minX < maxOriginX - 1
    }

    private mutating func accumulate(dx: CGFloat, dy: CGFloat, canGoBack: Bool, canGoForward: Bool) -> Outcome {
        switch self.state {
        case .idle, .rejected:
            return .passThrough
        case let .deciding(totalX, totalY):
            let x = totalX + dx
            let y = totalY + dy
            guard abs(x) + abs(y) >= Self.decisionSlop else {
                self.state = .deciding(dx: x, dy: y)
                return .passThrough
            }
            // Mostly sideways: a diagonal or vertical scroll stays a scroll.
            let direction: Direction = x > 0 ? .back : .forward
            let isAllowed = direction == .back ? canGoBack : canGoForward
            guard isAllowed, x != 0, abs(x) > abs(y) * 2 else {
                self.state = .rejected
                return .passThrough
            }
            self.state = .tracking(direction, offset: abs(x))
            return .tracking(direction, progress: Self.progress(forOffset: abs(x)))
        case let .tracking(direction, offset):
            let travel = direction == .back ? dx : -dx
            let newOffset = max(offset + travel, 0)
            self.state = .tracking(direction, offset: newOffset)
            return .tracking(direction, progress: Self.progress(forOffset: newOffset))
        }
    }
}

// MARK: - NavigationSwipeBackAction

/// Goes back one level in the enclosing navigation stack. Provided by
/// `navigationSwipeBack(path:)` on the stack to its root content, where the
/// destination builders hand it to each pushed page.
///
/// Back goes through ``NavigationHistory``, which keeps what it closed so
/// Forward can open it again.
struct NavigationSwipeBackAction: @unchecked Sendable {
    let canGoBack: @MainActor () -> Bool
    let goBack: @MainActor () -> Void
    /// Opens again what `goBack` closed, for a page pushed by a flag rather
    /// than a path; nil when Forward can't bring it back.
    let goForward: (@MainActor () -> Void)?
    /// For a stack's path: goes back and says how Forward returns.
    let goBackReturningForward: (@MainActor () -> NavigationForwardStep?)?

    /// For a page pushed by a flag: `goBack` clears the flag, `goForward`
    /// sets it again.
    init(
        canGoBack: @escaping @MainActor () -> Bool,
        goBack: @escaping @MainActor () -> Void,
        goForward: (@MainActor () -> Void)? = nil
    ) {
        self.canGoBack = canGoBack
        self.goBack = goBack
        self.goForward = goForward
        self.goBackReturningForward = nil
    }

    /// For a stack's path: `goBackReturningForward` pops a page and returns
    /// how to push it again.
    init(
        canGoBack: @escaping @MainActor () -> Bool,
        goBackReturningForward: @escaping @MainActor () -> NavigationForwardStep?
    ) {
        self.canGoBack = canGoBack
        self.goBack = { _ = goBackReturningForward() }
        self.goForward = nil
        self.goBackReturningForward = goBackReturningForward
    }
}

// MARK: - NavigationForwardStep

/// What Back closed, kept by ``NavigationHistory`` so Forward can open it
/// again.
struct NavigationForwardStep {
    /// Whether the window still shows what Back left: a newer navigation, or
    /// the stack going away, makes the step stale.
    let isCurrent: @MainActor () -> Bool
    let goForward: @MainActor () -> Void
}

extension EnvironmentValues {
    @Entry var navigationSwipeBackAction: NavigationSwipeBackAction?
    /// Whether this is a page pushed onto a navigation stack rather than a
    /// section's root page. Set by `navigationSwipeBackTarget(_:)`.
    @Entry var isPushedNavigationPage = false
    /// Names the section whose navigation stack is below, so Search can put
    /// its path back (``NavigationHistory``). Set by the main window.
    @Entry var navigationStackKey: NavigationStackKey?
}

// MARK: - View Modifiers

extension View {
    /// Lets pages pushed onto this stack go back with a trackpad swipe to the
    /// right, the way browsers do, and with the toolbar's Back, whose pages
    /// Forward can open again.
    ///
    /// Apply to each `NavigationStack` that has a path. The destination
    /// builders pass the action on to each pushed page, whose
    /// `navigationSwipeBackTarget(_:)` does the tracking. The stack itself
    /// can't carry the target: SwiftUI detaches a covered page's views from
    /// the window, so only the page on top is reachable.
    func navigationSwipeBack(path: Binding<NavigationPath>) -> some View {
        self.modifier(NavigationStackHistoryModifier(
            path: path,
            isEmpty: \.isEmpty,
            removeLast: { $0.removeLast() }
        ))
    }

    /// `navigationSwipeBack(path:)` for a stack whose path is a typed array,
    /// like YouTube's `[YouTubeRoute]`.
    func navigationSwipeBack(path: Binding<[some Equatable]>) -> some View {
        self.modifier(NavigationStackHistoryModifier(
            path: path,
            isEmpty: \.isEmpty,
            removeLast: { $0.removeLast() }
        ))
    }

    /// Tracks the trackpad swipe back on a pushed page and shows its indicator.
    /// Applied by the navigation destination builders to every pushed page,
    /// and passed on to destinations the page declares itself.
    /// Follows the "Swipe between pages" gesture in System Settings → Trackpad
    /// (two fingers, or three) and Settings → General → Swipe to Go Back.
    /// It also hands the page to the toolbar's Back button, which replaces
    /// the stack's own back button.
    ///
    /// - Parameter action: the stack's action, read from the environment where
    ///   the destination is declared. A pushed page doesn't inherit it: inside a
    ///   `NavigationSplitView`, pushed pages take the split view's environment,
    ///   not the stack's.
    func navigationSwipeBackTarget(_ action: NavigationSwipeBackAction?) -> some View {
        self.modifier(NavigationSwipeBackTargetModifier(action: action))
    }

    /// Goes forward with a trackpad swipe to the left, to a page Back left,
    /// anywhere in the window, and shows the indicator at its trailing edge.
    /// Applied once, to the main window's content.
    func navigationSwipeForwardTarget() -> some View {
        self.modifier(NavigationSwipeForwardTargetModifier())
    }

    /// `navigationDestination(for:destination:)` whose pages go back with the
    /// trackpad swipe. Use it for destinations a view declares itself, outside
    /// the shared destination builders. Like them, it reads the stack's action
    /// where it is declared and hands it to each pushed page.
    func swipeBackNavigationDestination<D: Hashable>(
        for _: D.Type,
        @ViewBuilder destination: @escaping (D) -> some View
    ) -> some View {
        self.modifier(SwipeBackNavigationDestinationModifier(destination: destination))
    }
}

// MARK: - NavigationStackHistoryModifier

/// Hands a stack's Back to its pages, and tells ``NavigationHistory`` about
/// the stack: each change to its path (a new page makes Forward stale), and
/// its path for Search's way back, which it also puts back when Search asks.
private struct NavigationStackHistoryModifier<Path: Equatable>: ViewModifier {
    @Binding var path: Path
    let isEmpty: (Path) -> Bool
    let removeLast: (inout Path) -> Void

    @Environment(\.navigationStackKey) private var key
    /// Says whether the stack is on screen: a Forward step for a stack
    /// that's gone would write to state nobody shows.
    @State private var token = NavigationStackToken()

    func body(content: Content) -> some View {
        content
            .environment(\.navigationSwipeBackAction, self.action)
            .onAppear {
                if let key = self.key, key.restoresOnAppear,
                   let restored = NavigationHistory.shared.takePendingRestore(for: key, as: Path.self)
                {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        self.path = restored
                    }
                }
                self.token.isOnScreen = true
                self.token.path = self.path
                self.notePath()
            }
            .onDisappear {
                // Another section, or the other source: its Forward steps
                // would write to a stack nobody shows.
                self.token.isOnScreen = false
                NavigationHistory.shared.revalidateForward()
            }
            .onChange(of: self.path) {
                self.token.path = self.path
                self.notePath()
                NavigationHistory.shared.stackPathDidChange()
            }
    }

    private func notePath() {
        guard let key = self.key else { return }
        NavigationHistory.shared.notePath(self.path, for: key)
    }

    private var action: NavigationSwipeBackAction {
        .popping(self.$path, isEmpty: self.isEmpty, removeLast: self.removeLast, stack: self.token)
    }
}

extension NavigationSwipeBackAction {
    /// Back for a stack's path: pops the last page. Forward pushes it again
    /// while the path is still where Back left it and the stack (`stack`)
    /// is still there.
    @MainActor
    static func popping<Path: Equatable>(
        _ path: Binding<Path>,
        isEmpty: @escaping (Path) -> Bool,
        removeLast: @escaping (inout Path) -> Void,
        stack token: NavigationStackToken
    ) -> Self {
        Self(
            canGoBack: { !isEmpty(path.wrappedValue) },
            goBackReturningForward: { [weak token] in
                guard !isEmpty(path.wrappedValue) else { return nil }
                let before = path.wrappedValue
                removeLast(&path.wrappedValue)
                let after = path.wrappedValue
                token?.path = after
                return NavigationForwardStep(
                    isCurrent: { [weak token] in
                        guard let token, token.isOnScreen else { return false }
                        return token.path as? Path == after
                    },
                    goForward: { [weak token] in
                        path.wrappedValue = before
                        token?.path = before
                    }
                )
            }
        )
    }
}

// MARK: - NavigationStackToken

/// Stands for a navigation stack in its Forward steps, which go stale once
/// it leaves the screen or goes away.
@MainActor
final class NavigationStackToken {
    var isOnScreen = true
    /// The stack's path as the stack itself last saw it. A Forward step reads
    /// it rather than the page's binding: while the page Back closed leaves
    /// the window, SwiftUI hands that page's binding the path from before Back.
    var path: Any?
}

// MARK: - SwipeBackNavigationDestinationModifier

private struct SwipeBackNavigationDestinationModifier<D: Hashable, Destination: View>: ViewModifier {
    let destination: (D) -> Destination

    @Environment(\.navigationSwipeBackAction) private var swipeBackAction

    func body(content: Content) -> some View {
        content.navigationDestination(for: D.self) { value in
            self.destination(value)
                .navigationSwipeBackTarget(self.swipeBackAction)
        }
    }
}

// MARK: - NavigationSwipeBackTargetModifier

private struct NavigationSwipeBackTargetModifier: ViewModifier {
    let action: NavigationSwipeBackAction?

    @State private var settings = SettingsManager.shared
    @State private var progress: CGFloat?

    func body(content: Content) -> some View {
        content
            // Destinations the page declares itself read the action from here.
            .environment(\.navigationSwipeBackAction, self.action)
            .environment(\.isPushedNavigationPage, self.action != nil)
            // The toolbar's own Back button replaces the stack's.
            .navigationBarBackButtonHidden(self.action != nil)
            .background {
                if let action = self.action {
                    NavigationBackAnchor(action: action)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background {
                if let action = self.action, self.settings.swipeToGoBackEnabled {
                    NavigationSwipeTarget(
                        canGoBack: action.canGoBack,
                        canGoForward: nil,
                        onProgress: { self.progress = $0 },
                        onComplete: { _ in NavigationHistory.shared.goBack(with: action) }
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay {
                NavigationSwipeIndicatorLayer(direction: .back, progress: self.progress)
            }
            .onChange(of: self.settings.swipeToGoBackEnabled) { _, isEnabled in
                if !isEnabled {
                    self.progress = nil
                }
            }
    }
}

// MARK: - NavigationSwipeForwardTargetModifier

private struct NavigationSwipeForwardTargetModifier: ViewModifier {
    @State private var settings = SettingsManager.shared
    @State private var progress: CGFloat?

    func body(content: Content) -> some View {
        content
            .background {
                if self.settings.swipeToGoBackEnabled {
                    NavigationSwipeTarget(
                        canGoBack: nil,
                        canGoForward: { NavigationHistory.shared.canGoForward },
                        onProgress: { self.progress = $0 },
                        onComplete: { _ in NavigationHistory.shared.goForward() }
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay {
                NavigationSwipeIndicatorLayer(direction: .forward, progress: self.progress)
            }
            .onChange(of: self.settings.swipeToGoBackEnabled) { _, isEnabled in
                if !isEnabled {
                    self.progress = nil
                }
            }
    }
}

// MARK: - NavigationSwipeIndicatorLayer

/// Holds the indicator at the edge the swipe comes from.
private struct NavigationSwipeIndicatorLayer: View {
    let direction: NavigationSwipeTracker.Direction
    let progress: CGFloat?

    var body: some View {
        ZStack(alignment: self.direction == .back ? .leading : .trailing) {
            if let progress = self.progress {
                NavigationSwipeIndicator(direction: self.direction, progress: progress)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: self.direction == .back ? .leading : .trailing)
        // The gesture is a rightward swipe back in every language, so the
        // indicator enters from the left edge in right-to-left ones too.
        .environment(\.layoutDirection, .leftToRight)
        .animation(AppAnimation.quick, value: self.progress == nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - NavigationSwipeIndicator

/// A chevron that slides in from the edge as the swipe progresses and fills
/// once letting go would go that way.
private struct NavigationSwipeIndicator: View {
    let direction: NavigationSwipeTracker.Direction
    let progress: CGFloat

    private static let diameter: CGFloat = 40
    private static let travel: CGFloat = 56

    private var isArmed: Bool {
        self.progress >= 1
    }

    private var offset: CGFloat {
        let shift = -Self.diameter + self.progress * Self.travel
        return self.direction == .back ? shift : -shift
    }

    var body: some View {
        Image(systemName: self.direction == .back ? "chevron.backward" : "chevron.forward")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(self.isArmed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: Self.diameter, height: Self.diameter)
            .compatGlass(tint: self.isArmed ? .accentColor : nil, in: .circle)
            .scaleEffect(self.isArmed ? 1.08 : 0.9)
            .opacity(min(1, 0.25 + self.progress))
            .offset(x: self.offset)
            .animation(AppAnimation.quick, value: self.isArmed)
            .onChange(of: self.isArmed) { _, isArmed in
                if isArmed {
                    HapticService.swipeThreshold()
                }
            }
    }
}

// MARK: - NavigationSwipeTarget

/// Registers its page (or, going forward, the window) with
/// ``NavigationSwipeMonitor``.
private struct NavigationSwipeTarget: NSViewRepresentable {
    let canGoBack: (@MainActor () -> Bool)?
    let canGoForward: (@MainActor () -> Bool)?
    let onProgress: @MainActor (CGFloat?) -> Void
    let onComplete: @MainActor (NavigationSwipeTracker.Direction) -> Void

    func makeNSView(context _: Context) -> NavigationSwipeTargetView {
        let view = NavigationSwipeTargetView(frame: .zero)
        self.update(view)
        NavigationSwipeMonitor.shared.register(view)
        return view
    }

    func updateNSView(_ view: NavigationSwipeTargetView, context _: Context) {
        self.update(view)
    }

    static func dismantleNSView(_ view: NavigationSwipeTargetView, coordinator _: ()) {
        view.onProgress?(nil)
        NavigationSwipeMonitor.shared.unregister(view)
    }

    private func update(_ view: NavigationSwipeTargetView) {
        view.canGoBack = self.canGoBack
        view.canGoForward = self.canGoForward
        view.onProgress = self.onProgress
        view.onComplete = self.onComplete
    }
}

// MARK: - NavigationSwipeTargetView

@MainActor
final class NavigationSwipeTargetView: NSView {
    var canGoBack: (@MainActor () -> Bool)?
    var canGoForward: (@MainActor () -> Bool)?
    var onProgress: (@MainActor (CGFloat?) -> Void)?
    var onComplete: (@MainActor (NavigationSwipeTracker.Direction) -> Void)?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    func canGo(_ direction: NavigationSwipeTracker.Direction) -> Bool {
        switch direction {
        case .back: self.canGoBack?() ?? false
        case .forward: self.canGoForward?() ?? false
        }
    }

    /// Whether the event's pointer location is over this page in its window.
    /// Pages covered by a later one are detached from the window, so only the
    /// page on top matches.
    func contains(_ event: NSEvent) -> Bool {
        guard let window = self.window,
              event.window === window,
              !self.isHiddenOrHasHiddenAncestor
        else {
            return false
        }
        return self.bounds.contains(self.convert(event.locationInWindow, from: nil))
    }
}

// MARK: - NavigationSwipeMonitor

/// One app-wide event monitor that routes each trackpad swipe back to the
/// innermost pushed page under the pointer, and each swipe forward to the
/// window.
@MainActor
final class NavigationSwipeMonitor {
    static let shared = NavigationSwipeMonitor()

    private var targets: [WeakTarget] = []
    private var monitor: Any?
    private var tracker = NavigationSwipeTracker()
    /// The targets under the pointer when the gesture began, one for each
    /// way it may go, until its direction is decided.
    private weak var backTarget: NavigationSwipeTargetView?
    private weak var forwardTarget: NavigationSwipeTargetView?
    private weak var activeTarget: NavigationSwipeTargetView?
    /// After a tracked swipe, its momentum scroll would move the page.
    private var swallowsMomentum = false
    /// When a tracked swipe last went back or forward.
    private var lastTrackedSwipe: ContinuousClock.Instant?

    private struct WeakTarget {
        weak var view: NavigationSwipeTargetView?
    }

    func register(_ view: NavigationSwipeTargetView) {
        self.targets.removeAll { $0.view == nil || $0.view === view }
        self.targets.append(WeakTarget(view: view))
        self.installIfNeeded()
    }

    /// The monitor stays installed after the last page goes: going back to a
    /// root page unregisters the page that tracked the swipe, and the swipe's
    /// momentum, which arrives after that, must still be swallowed. With no
    /// pages registered it returns each event untouched.
    func unregister(_ view: NavigationSwipeTargetView) {
        self.targets.removeAll { $0.view == nil || $0.view === view }
        if self.activeTarget === view {
            self.activeTarget = nil
            self.tracker = NavigationSwipeTracker()
        }
    }

    private func installIfNeeded() {
        guard self.monitor == nil else { return }
        self.monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    /// Returns whether the event was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .swipe:
            self.handleThreeFingerSwipe(event)
        case .scrollWheel:
            self.handleScroll(event)
        default:
            false
        }
    }

    /// A three-finger page swipe ("Swipe with three fingers" or "with two or
    /// three fingers" in System Settings) arrives as one discrete event; a
    /// positive `deltaX` means back and a negative one forward, as in WebKit.
    /// One that lands while a tracked swipe runs or right after it finished
    /// is the same gesture.
    private func handleThreeFingerSwipe(_ event: NSEvent) -> Bool {
        let followsTrackedSwipe = self.lastTrackedSwipe.map { ContinuousClock.now - $0 < .seconds(1) } ?? false
        guard event.deltaX != 0, !self.tracker.isTracking, !followsTrackedSwipe else { return false }
        let direction: NavigationSwipeTracker.Direction = event.deltaX > 0 ? .back : .forward
        guard let target = self.target(for: event, going: direction) else { return false }
        target.onComplete?(direction)
        return true
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        if event.momentumPhase != [] {
            let swallows = self.swallowsMomentum
            if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                self.swallowsMomentum = false
            }
            return swallows
        }
        guard NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              event.hasPreciseScrollingDeltas,
              let phase = Self.phase(of: event)
        else {
            return false
        }

        if phase == .began {
            self.swallowsMomentum = false
            self.activeTarget = nil
            self.backTarget = self.target(for: event, going: .back)
            self.forwardTarget = self.target(for: event, going: .forward)
        }
        guard self.backTarget != nil || self.forwardTarget != nil || self.activeTarget != nil else { return false }

        // Fingers moving right read as a positive delta with natural scrolling
        // on, and as a negative one with it off.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        // Only read while the direction is undecided; skipping it otherwise
        // keeps the view-tree search out of ordinary scrolling.
        let needsDecision = phase == .began || self.tracker.isDeciding
        let canGoBack = needsDecision
            && (self.backTarget?.canGo(.back) ?? false)
            && !Self.scrollRoomExists(under: event, going: .back)
        let canGoForward = needsDecision
            && (self.forwardTarget?.canGo(.forward) ?? false)
            && !Self.scrollRoomExists(under: event, going: .forward)
        let outcome = self.tracker.handle(
            phase,
            dx: event.scrollingDeltaX * sign,
            dy: event.scrollingDeltaY,
            canGoBack: canGoBack,
            canGoForward: canGoForward
        )

        switch outcome {
        case .passThrough:
            return false
        case let .tracking(direction, progress):
            if self.activeTarget == nil {
                self.activeTarget = direction == .back ? self.backTarget : self.forwardTarget
            }
            self.activeTarget?.onProgress?(progress)
            return true
        case let .completed(direction):
            let target = self.activeTarget
            self.finishTracking()
            target?.onProgress?(nil)
            target?.onComplete?(direction)
            self.lastTrackedSwipe = .now
            return true
        case .cancelled:
            let target = self.activeTarget
            self.finishTracking()
            target?.onProgress?(nil)
            return true
        }
    }

    private func finishTracking() {
        self.swallowsMomentum = true
        self.activeTarget = nil
        self.backTarget = nil
        self.forwardTarget = nil
    }

    /// The innermost registered target under the pointer that can go that
    /// way: a pushed page going back, the window going forward.
    private func target(for event: NSEvent, going direction: NavigationSwipeTracker.Direction) -> NavigationSwipeTargetView? {
        self.targets
            .compactMap(\.view)
            .filter { $0.contains(event) && $0.canGo(direction) }
            .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    private static func phase(of event: NSEvent) -> NavigationSwipeTracker.Phase? {
        if event.phase.contains(.began) {
            return .began
        }
        if event.phase.contains(.changed) {
            return .changed
        }
        if event.phase.contains(.ended) {
            return .ended
        }
        if event.phase.contains(.cancelled) {
            return .cancelled
        }
        return nil
    }

    /// Whether a horizontal scroller under the pointer (a shelf, a carousel)
    /// can still scroll the way a swipe in `direction` moves it. Like a
    /// browser page, it keeps the swipe until it reaches that edge. Rightward
    /// finger motion (back) moves content toward its leading edge with
    /// natural scrolling and toward its trailing one without, and leftward
    /// motion (forward) the other way, so the edge comes from that setting
    /// rather than this event's delta, which can be zero on the event that
    /// settles the direction.
    private static func scrollRoomExists(under event: NSEvent, going direction: NavigationSwipeTracker.Direction) -> Bool {
        guard let contentView = event.window?.contentView else { return false }
        let movesTowardLeadingEdge = event.isDirectionInvertedFromDevice == (direction == .back)
        return Self.scrollRoomExists(
            in: contentView,
            at: event.locationInWindow,
            towardLeadingEdge: movesTowardLeadingEdge
        )
    }

    /// Searches the view tree rather than following `hitTest(_:)`: SwiftUI's
    /// hit testing lands in the page's vertical scroll view and skips the
    /// nested horizontal ones.
    private static func scrollRoomExists(
        in view: NSView,
        at pointInWindow: NSPoint,
        towardLeadingEdge: Bool
    ) -> Bool {
        guard !view.isHidden, view.convert(view.bounds, to: nil).contains(pointInWindow) else {
            return false
        }
        if let scrollView = view as? NSScrollView,
           let documentView = scrollView.documentView,
           NavigationSwipeTracker.hasHorizontalScrollRoom(
               visible: scrollView.contentView.bounds,
               document: documentView.frame,
               clipInsets: scrollView.contentView.contentInsets,
               towardLeadingEdge: towardLeadingEdge
           )
        {
            return true
        }
        return view.subviews.contains {
            Self.scrollRoomExists(in: $0, at: pointInWindow, towardLeadingEdge: towardLeadingEdge)
        }
    }
}
