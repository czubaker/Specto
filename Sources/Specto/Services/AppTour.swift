#if os(macOS)
    import AppKit
#endif
import Foundation
import Observation

// MARK: - TourAnchor

/// A control the Specto tour points at (ADR-0067). Each one carries
/// ``SwiftUI/View/tourAnchor(_:)``, which shows its step in a popover.
enum TourAnchor: String, CaseIterable, Sendable {
    case sourceSwitch
    case tabs
    case search
    case accountMenu
    case playerBar
    /// The video slot at the YouTube player bar's leading end, where a video
    /// you leave keeps playing (ADR-0073).
    case playerBarVideo
    /// Clear History on the History pages, shown only to the Guest, whose
    /// history is kept on this Mac (ADR-0069).
    case guestHistory
    /// The toolbar's inbox while the Guest is active, which lists new
    /// uploads from its channels (ADR-0071).
    case guestNotifications
    /// The filter chip beside a channel tab's sorts (Members only, Public),
    /// there only on a channel with memberships.
    case channelFilters
    /// The category buttons right above Home's recommendations in YouTube,
    /// there only while Home has recommendations and the categories are
    /// buttons (ADR-0081).
    case homeCategories
    /// The buttons beside the short on the Shorts page (ADR-0084), there once a short is on
    /// screen.
    case shortsControls
}

// MARK: - TourStep

/// What the tour says at one control.
struct TourStep: Equatable, Sendable {
    let anchor: TourAnchor
    let symbol: String
    let title: String
    let message: String
    /// What the shortcut below the message does, and its keys, one per key cap.
    var shortcutTitle: String?
    var shortcut: [String] = []
    /// The release that added this control or last changed it: people updating
    /// from an earlier release are walked through it once. Nil for a control
    /// unchanged since the tour began.
    var revision: WhatsNew.Version?
}

// MARK: - TourCatalog

/// Every step of the tour, in the order it runs.
///
/// A release that adds, moves, or changes a control people use updates the
/// control's step here, or adds one, and sets its `revision` to that release,
/// so people updating are shown the change once (AGENTS.md, ADR-0067).
enum TourCatalog {
    static var steps: [TourStep] {
        [
            TourStep(
                anchor: .sourceSwitch,
                symbol: AppSource.switchSymbol,
                title: String(localized: "Two Apps in One"),
                message: String(localized: "This button switches between YouTube Music and YouTube. Each keeps its own pages and player."),
                shortcutTitle: String(localized: "Shortcut"),
                shortcut: ["⇧", "⌘", "Y"],
                // 1.10.0: the button shows two arrows, the same from either
                // side, instead of the other source's symbol.
                revision: "1.10.0"
            ),
            TourStep(
                anchor: .tabs,
                symbol: "square.grid.2x2",
                title: String(localized: "Your Sections"),
                message: String(localized: "Home, Explore, Library, and more. Tabs in Bar, in the account menu, picks which ones show here. In YouTube, a tab keeps the page you left it on; click it again for its first page."),
                // 1.10.0: YouTube's tabs keep the pages left open on them
                // (ADR-0082).
                revision: "1.10.0"
            ),
            TourStep(
                anchor: .search,
                symbol: "magnifyingglass",
                title: String(localized: "Search Everything"),
                message: String(localized: "Songs, artists, albums, videos, and channels, from any page."),
                shortcutTitle: String(localized: "Shortcut"),
                shortcut: ["⌘", "F"]
            ),
            TourStep(
                anchor: .accountMenu,
                symbol: "person.crop.circle",
                title: String(localized: "Account and Settings"),
                message: String(localized: "Without an account, you’re the Guest, with your library on this Mac. Sign in, switch accounts, move your library, change the look, and customize the player bar from this menu. Settings › YouTube also has a lighter video player to try."),
                shortcutTitle: String(localized: "Settings"),
                shortcut: ["⌘", ","],
                // 1.4.0: the Guest, with a library on this Mac, replaced Guest
                // Mode. 1.6.0: Move Library (ADR-0072). 1.8.0: the Lighter
                // Video Player in Settings › YouTube (ADR-0075).
                revision: "1.8.0"
            ),
            TourStep(
                anchor: .playerBar,
                symbol: "play.circle",
                title: String(localized: "Your Player"),
                message: String(localized: "Play, pause, and skip here or with your keyboard’s media keys. Right-click the bar to choose its buttons, like Share, or put a volume slider right on it. For videos, Save to Playlist starts with Watch Later."),
                shortcutTitle: String(localized: "Play or pause"),
                shortcut: [String(localized: "Space Bar")],
                // 1.8.0: the Volume Slider item (ADR-0077), and Watch Later
                // heads every Save to Playlist list, with its checkmark (the
                // player bar's menu, gear menu, and a video's Add to Playlist).
                // 1.10.0: Share for the song playing, an item the YouTube
                // Music bar offers as YouTube's does.
                revision: "1.10.0"
            ),
            // Shows once a YouTube video plays with Shrink into Player Bar
            // chosen, the choice for anyone who never changed it.
            TourStep(
                anchor: .playerBarVideo,
                symbol: "rectangle.bottomhalf.inset.filled",
                title: String(localized: "Keep Watching Anywhere"),
                message: String(localized: "Leave a playing video and it keeps going here, in the player bar. Click it to go back to the video. Settings › YouTube chooses whether it shrinks here, pops out to a window, or stops. Right-click the bar to add Close Video. Sponsor reads and other parts SponsorBlock's community marked are skipped and shown in color on the timeline; Settings › YouTube chooses which. To keep a video in sight on every desktop, choose View › Enter Picture in Picture, or pop it out to a window with Float on Top on."),
                // 1.7.0: the video shrinks into the bar (ADR-0073). 1.8.0: no
                // buttons over it; Close Video is a player bar item. 1.12.0:
                // SponsorBlock is built in (ADR-0083). 1.14.0: the system's
                // Picture in Picture, and a pinned window on every desktop
                // (ADR-0085).
                revision: "1.14.0"
            ),
            // Shows on a YouTube Home that has the category buttons: one with
            // recommendations, so not the Guest's, and not with the categories
            // set to rows in Settings.
            TourStep(
                anchor: .homeCategories,
                symbol: "square.grid.2x2",
                title: String(localized: "Categories on Home"),
                message: String(localized: "Click a category to see its videos in place of the recommendations, and All to bring them back. Settings › YouTube › Home changes the order, or shows each category as a row of videos. Pinch on the trackpad to change the size of the cards."),
                // 1.10.0: Home opens on the recommendations, with the
                // categories as a row of buttons above them (ADR-0081).
                revision: "1.10.0"
            ),
            // Shows only to the Guest, the first time History has something
            // in it; for a Google account it stays waiting for the control.
            TourStep(
                anchor: .guestHistory,
                symbol: "clock.arrow.circlepath",
                title: String(localized: "History on This Mac"),
                message: String(localized: "What you play as the Guest stays on this Mac. Clear it here, or right-click a song or video and choose Remove from History."),
                revision: "1.4.0"
            ),
            // Shows only to the Guest, in YouTube, where the inbox lists new
            // uploads from its channels; an account's inbox is YouTube's own.
            TourStep(
                anchor: .guestNotifications,
                symbol: "bell",
                title: String(localized: "New From Your Channels"),
                message: String(localized: "New videos from channels you subscribe to as the Guest show up here, checked from this Mac every half hour. Your YouTube Home shows the newest ones too, apart from Shorts."),
                revision: "1.5.0"
            ),
            // Shows on the first channel with memberships opened: only such a
            // channel offers filters.
            TourStep(
                anchor: .channelFilters,
                symbol: "line.3.horizontal.decrease",
                title: String(localized: "Channel Filters"),
                message: String(localized: "On a channel with memberships, show only its videos for members, or only its public ones. Pick the filter again to see them all."),
                // 1.8.1: the filters have their own chip; they were offered
                // as sorts before. 1.11.0: the chips take Home's glass look.
                revision: "1.11.0"
            ),
            // Shows the first time a short is on the Shorts page.
            TourStep(
                anchor: .shortsControls,
                symbol: "rectangle.portrait.on.rectangle.portrait.angled",
                title: String(localized: "Shorts"),
                message: String(localized: "Scroll, or press ↑ and ↓, for the next short, and Space to pause it. A short starts when you ask for one. Click the channel for its page, and Comments to read them beside the short."),
                // 1.13.0: Shorts on the Mac (ADR-0084).
                revision: "1.13.0"
            ),
        ]
    }

    static func step(for anchor: TourAnchor, in steps: [TourStep] = Self.steps) -> TourStep? {
        steps.first { $0.anchor == anchor }
    }
}

// MARK: - TourEntry

/// A step still to show: part of the whole tour, or the change a release made
/// to its control.
struct TourEntry: Hashable, Sendable {
    let anchor: TourAnchor
    /// The release whose change this entry shows; nil for the whole tour.
    var changedIn: WhatsNew.Version?

    var storageValue: String {
        guard let changedIn else { return self.anchor.rawValue }
        return "\(self.anchor.rawValue)@\(changedIn.description)"
    }

    init(anchor: TourAnchor, changedIn: WhatsNew.Version? = nil) {
        self.anchor = anchor
        self.changedIn = changedIn
    }

    init?(storageValue: String) {
        let parts = storageValue.split(separator: "@", maxSplits: 1).map(String.init)
        guard let first = parts.first, let anchor = TourAnchor(rawValue: first) else { return nil }
        self.anchor = anchor
        self.changedIn = parts.count == 2 ? WhatsNew.Version(stringLiteral: parts[1]) : nil
    }
}

// MARK: - TourProgressStore

/// Persists the steps still to show and the release the person last ran, so a
/// step is shown once, and a step whose control isn't on screen yet (the
/// player bar before anything plays) waits for it, across launches too.
struct TourProgressStore: @unchecked Sendable {
    private static let pendingKey = "com.czubaker.specto.tour.pending"
    private static let lastVersionKey = "com.czubaker.specto.tour.lastVersion"
    private static let welcomePendingKey = "com.czubaker.specto.tour.welcomePending"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var pending: [TourEntry] {
        get {
            (self.defaults.stringArray(forKey: Self.pendingKey) ?? []).compactMap(TourEntry.init(storageValue:))
        }
        nonmutating set {
            self.defaults.set(newValue.map(\.storageValue), forKey: Self.pendingKey)
        }
    }

    var lastVersion: WhatsNew.Version? {
        get {
            self.defaults.string(forKey: Self.lastVersionKey).map(WhatsNew.Version.init(stringLiteral:))
        }
        nonmutating set {
            self.defaults.set(newValue?.description, forKey: Self.lastVersionKey)
        }
    }

    /// Whether the welcome card is still to be answered: quitting with it up
    /// brings it back, rather than starting the popovers unasked.
    var isWelcomePending: Bool {
        get {
            self.defaults.bool(forKey: Self.welcomePendingKey)
        }
        nonmutating set {
            self.defaults.set(newValue, forKey: Self.welcomePendingKey)
        }
    }
}

// MARK: - TourPlanner

/// Decides what a launch shows: the welcome card and the whole tour on the
/// first launch; after an update, the steps whose controls changed since the
/// release the person last ran; otherwise what an earlier launch left waiting.
enum TourPlanner {
    /// What's known about the person's use of Specto at launch.
    struct History: Equatable {
        /// The release the person last ran with the tour in it.
        var lastVersion: WhatsNew.Version?
        /// Whether this is Specto's first launch on this Mac.
        var isFreshInstall = false
        /// The newest release whose What's New the person saw: for someone
        /// updating from before the tour, the release they ran.
        var lastPresentedWhatsNew: WhatsNew.Version?
        /// Steps an earlier launch left waiting.
        var pending: [TourEntry] = []
    }

    struct Launch: Equatable {
        var showsWelcome: Bool
        var pending: [TourEntry]
        var lastVersion: WhatsNew.Version
    }

    static func plan(current: WhatsNew.Version, history: History, steps: [TourStep]) -> Launch {
        let lastVersion = history.lastVersion
        if lastVersion == nil, history.isFreshInstall {
            return Launch(
                showsWelcome: true,
                pending: steps.map { TourEntry(anchor: $0.anchor) },
                lastVersion: current
            )
        }
        // Someone who used Specto before the tour knows its controls: only
        // later changes count.
        let since = lastVersion ?? history.lastPresentedWhatsNew ?? current
        var result = history.pending
        for step in steps {
            guard let revision = step.revision, revision > since, revision <= current,
                  !result.contains(where: { $0.anchor == step.anchor })
            else { continue }
            result.append(TourEntry(anchor: step.anchor, changedIn: revision))
        }
        return Launch(showsWelcome: false, pending: result, lastVersion: max(since, current))
    }
}

// MARK: - AppTour

/// Runs the Specto tour (ADR-0067): a welcome card on the first launch, then a
/// popover at each control in turn, with Skip Tour to stop. Help → Specto Tour
/// runs it again. After an update, the controls a release changed get their
/// popovers once.
///
/// A step shows only while its control is on screen, Specto is the active app
/// and nothing else holds the window; one whose control isn't there waits for
/// it, so the player bar's step comes up the first time something plays.
@MainActor
@Observable
final class AppTour {
    #if os(macOS)
        static let shared = AppTour()
    #else
        /// The iPad's steps, at its own controls (`IPadTourCatalog`), a second apart: iPadOS
        /// opens no popover from a toolbar item while the one before it there is still going,
        /// and SwiftUI then reports the new one closed, which counted its step as seen (seen on
        /// the iPad, 2026-12-14, Search then the account).
        static let shared = AppTour(presentationDelay: .seconds(1), steps: { IPadTourCatalog.steps })
    #endif

    /// Whether the welcome card is up.
    private(set) var showsWelcome = false

    /// The step whose popover is up.
    private(set) var presented: TourEntry?

    /// The steps still to show, in no particular order: they run in the
    /// catalog's.
    private(set) var pending: [TourEntry] = []

    /// How many steps this run has shown, for "2 of 4".
    private(set) var shownInRun = 0

    /// Whether a sheet, the command bar, or sign-in holds the window: the
    /// tour waits, and a popover that's up goes away until it's free.
    var isBlocked = false {
        didSet {
            guard self.isBlocked != oldValue else { return }
            self.holdDidChange()
        }
    }

    /// Whether Specto is the active app. While it isn't, the tour waits, and
    /// the popover that's up goes away with its step still to show: switching
    /// apps closes it, and that isn't having seen it.
    var isAppActive = true {
        didSet {
            guard self.isAppActive != oldValue else { return }
            self.holdDidChange()
        }
    }

    @ObservationIgnored private var mountedAnchors: [TourAnchor: Int] = [:]
    /// The step whose popover a hold or its control going away took down: it
    /// comes back first, before steps earlier in the catalog.
    @ObservationIgnored private var interrupted: TourEntry?
    @ObservationIgnored private var activationObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var presentationTask: Task<Void, Never>?
    @ObservationIgnored private let store: TourProgressStore
    @ObservationIgnored private let presentationDelay: Duration
    @ObservationIgnored private let steps: () -> [TourStep]

    init(
        store: TourProgressStore = TourProgressStore(),
        presentationDelay: Duration = .milliseconds(450),
        steps: @escaping () -> [TourStep] = { TourCatalog.steps }
    ) {
        self.store = store
        self.presentationDelay = presentationDelay
        self.steps = steps
    }

    // MARK: Launch and restart

    #if os(macOS)
        /// Decides what this launch shows, from the app's first moments; UI
        /// tests run without the tour.
        static func prepareAtLaunch() {
            guard !UITestConfig.isUITestMode else { return }
            self.shared.followAppActivation()
            self.shared.prepareForLaunch(isFreshInstall: LaunchHistory.isFreshInstall)
        }

        /// Keeps `isAppActive` up to date. Specto hears that it's no longer active
        /// before a popover closes for it, so the step isn't counted as seen.
        ///
        /// Called while the app is still starting, so it doesn't read
        /// `NSApplication` yet: once Specto finishes launching, `isActiveNow` says
        /// where it starts, for a launch that never comes to the front (a login
        /// item, `open -g`).
        func followAppActivation(
            notificationCenter: NotificationCenter = .default,
            isActiveNow: @escaping @MainActor @Sendable () -> Bool = { NSApp?.isActive ?? true }
        ) {
            guard self.activationObservers.isEmpty else { return }
            let changes: [(Notification.Name, @MainActor @Sendable () -> Bool)] = [
                (NSApplication.didFinishLaunchingNotification, isActiveNow),
                (NSApplication.didResignActiveNotification, { false }),
                (NSApplication.didBecomeActiveNotification, { true }),
            ]
            self.activationObservers = changes.map { name, isActive in
                // A nil queue runs the block as the notification is posted, on
                // the main thread, before the popover hears of the switch.
                notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.isAppActive = isActive()
                    }
                }
            }
        }
    #endif

    /// Decides what this launch shows. A new person's first launch also counts
    /// this release's What's New as seen: there is nothing new to them yet.
    func prepareForLaunch(
        isFreshInstall: Bool,
        currentVersion: WhatsNew.Version = .current(),
        whatsNewStore: WhatsNewVersionStore = WhatsNewVersionStore()
    ) {
        let history = TourPlanner.History(
            lastVersion: self.store.lastVersion,
            isFreshInstall: isFreshInstall,
            lastPresentedWhatsNew: whatsNewStore.presentedVersions.max(),
            pending: self.store.pending
        )
        let plan = TourPlanner.plan(current: currentVersion, history: history, steps: self.steps())
        self.pending = plan.pending
        self.store.pending = plan.pending
        self.store.lastVersion = plan.lastVersion
        if plan.showsWelcome {
            whatsNewStore.markPresented(currentVersion)
        }
        self.setShowsWelcome(plan.showsWelcome || self.store.isWelcomePending)
        self.schedulePresentation()
    }

    /// Help → Specto Tour: the welcome card and every step again.
    func restart() {
        self.presentationTask?.cancel()
        self.presented = nil
        self.interrupted = nil
        self.setPending(self.steps().map { TourEntry(anchor: $0.anchor) })
        self.shownInRun = 0
        self.setShowsWelcome(true)
    }

    // MARK: Welcome card

    /// The welcome card's Show Me Around.
    func beginSteps() {
        self.setShowsWelcome(false)
        self.shownInRun = 0
        self.schedulePresentation()
    }

    /// Skip Tour, on the welcome card or a step: nothing more is shown,
    /// including steps still waiting for their controls.
    func skip() {
        self.presentationTask?.cancel()
        self.setShowsWelcome(false)
        self.presented = nil
        self.interrupted = nil
        self.setPending([])
    }

    // MARK: Steps

    /// The popover's Next, Done, or Got It.
    func advance() {
        guard let presented = self.presented else { return }
        self.setPending(self.pending.filter { $0 != presented })
        self.presented = nil
        self.shownInRun += 1
        self.schedulePresentation()
    }

    /// A popover closed without its button: a click outside it or Escape
    /// counts as having seen it.
    func popoverDidClose(for anchor: TourAnchor) {
        guard self.presented?.anchor == anchor else { return }
        self.advance()
    }

    /// The step at the presented popover, with what its card shows.
    func step(for entry: TourEntry) -> TourStep? {
        TourCatalog.step(for: entry.anchor, in: self.steps())
    }

    /// Steps left with their controls on screen, the one up included.
    var remainingOnScreen: Int {
        self.pending.count { self.isMounted($0.anchor) }
    }

    /// Whether Skip Tour would drop more than the step that's up: others are
    /// still to show, on screen or waiting for their controls.
    var canSkip: Bool {
        self.pending.count > 1
    }

    // MARK: Anchors

    func mount(_ anchor: TourAnchor) {
        self.mountedAnchors[anchor, default: 0] += 1
        if self.mountedAnchors[anchor] == 1 {
            self.schedulePresentation()
        }
    }

    func unmount(_ anchor: TourAnchor) {
        let count = (self.mountedAnchors[anchor] ?? 1) - 1
        self.mountedAnchors[anchor] = count > 0 ? count : nil
        guard count <= 0, self.presented?.anchor == anchor else { return }
        // The control went away with its step up: show it again when it's back.
        self.interrupt()
        self.schedulePresentation()
    }

    func isMounted(_ anchor: TourAnchor) -> Bool {
        (self.mountedAnchors[anchor] ?? 0) > 0
    }

    // MARK: Private

    /// The next step to show: the first in the catalog's order that's still
    /// to show and whose control is on screen.
    var nextEntry: TourEntry? {
        guard !self.showsWelcome, !self.isHeld else { return nil }
        if let interrupted = self.interrupted, self.pending.contains(interrupted),
           self.isMounted(interrupted.anchor)
        {
            return interrupted
        }
        for step in self.steps() where self.isMounted(step.anchor) {
            if let entry = self.pending.first(where: { $0.anchor == step.anchor }) {
                return entry
            }
        }
        return nil
    }

    /// Whether something holds the tour: a sheet, or another app in front.
    private var isHeld: Bool {
        self.isBlocked || !self.isAppActive
    }

    /// Takes the popover down while the tour is held, its step still to
    /// show, and brings it back once nothing holds it.
    private func holdDidChange() {
        if self.isHeld {
            self.presentationTask?.cancel()
            self.interrupt()
        } else {
            self.schedulePresentation()
        }
    }

    /// Takes the popover down without counting its step as seen.
    private func interrupt() {
        if let presented = self.presented {
            self.interrupted = presented
        }
        self.presented = nil
    }

    private func setPending(_ entries: [TourEntry]) {
        self.pending = entries
        self.store.pending = entries
    }

    private func setShowsWelcome(_ showsWelcome: Bool) {
        self.showsWelcome = showsWelcome
        self.store.isWelcomePending = showsWelcome
    }

    /// Shows the next step after a beat, so one popover closes before the
    /// next opens and a control that just appeared has settled.
    private func schedulePresentation() {
        guard self.presented == nil, !self.pending.isEmpty else { return }
        self.presentationTask?.cancel()
        self.presentationTask = Task { [weak self, presentationDelay] in
            try? await Task.sleep(for: presentationDelay)
            guard !Task.isCancelled, let self, self.presented == nil else { return }
            self.presented = self.nextEntry
            if let presented = self.presented, presented == self.interrupted {
                self.interrupted = nil
            }
        }
    }
}

// MARK: - LaunchHistory

/// Whether this is Specto's first launch on this Mac: its preferences are
/// empty. Read before anything at launch writes them.
enum LaunchHistory {
    static let isFreshInstall: Bool = {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        return UserDefaults.standard.persistentDomain(forName: bundleID)?.isEmpty ?? true
    }()
}
