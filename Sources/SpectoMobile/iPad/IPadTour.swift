import SwiftUI
import UIKit

// MARK: - IPadTourCatalog

/// The iPad's steps of the Specto tour (ADR-0067), at the controls of a window with the Mac's
/// player bar: the Mac's steps where the iPad's control does what the Mac's does, and in the
/// iPad's words where it doesn't (no right-click, no Guest). One step per main control.
///
/// The iPad's tour starts with this release, so no step has a `revision` yet: everyone who has
/// the app sees every step once. A release that changes one of these controls sets its step's
/// `revision` to the iPad app's own version (`MARKETING_VERSION` in `Config/Mobile.xcconfig`),
/// which is what `WhatsNew.Version.current()` reads on the iPad; the Mac's release numbers mean
/// nothing here.
enum IPadTourCatalog {
    static var steps: [TourStep] {
        [
            TourStep(
                anchor: .sourceSwitch,
                symbol: "arrow.left.arrow.right",
                title: String(localized: "Two Apps in One"),
                message: String(localized: "This button switches between YouTube Music and YouTube. Each keeps its own pages and player."),
                shortcutTitle: String(localized: "Shortcut"),
                shortcut: ["⇧", "⌘", "Y"]
            ),
            TourStep(
                anchor: .tabs,
                symbol: "square.grid.2x2",
                title: String(localized: "Your Sections"),
                message: String(localized: "Home, Explore, Library, and more. Tabs in Bar, in the account menu, picks which ones show here.")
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
                message: String(localized: "Sign in, switch accounts, change the look, and customize the player bar from this menu.")
            ),
            // Shows once a video is in the bar and paused: the bar is there only with a video.
            TourStep(
                anchor: .playerBar,
                symbol: "play.circle",
                title: String(localized: "Your Player"),
                message: String(localized: "Play, pause, and skip here. Touch and hold the bar to choose its buttons, like Share."),
                shortcutTitle: String(localized: "Play or pause"),
                shortcut: [String(localized: "Space Bar")]
            ),
        ]
    }
}

// MARK: - IPadTour

/// The Specto tour on iPad: the Mac's (`AppTour`), with the iPad's steps, in a window with the
/// Mac's player bar, at the controls the Mac's tour points at. The iPhone and a narrow window
/// have none of it.
///
/// It shows on a tab's first page only, and waits while the window is narrow, the video's page
/// or a sheet is up, or something plays: a card over a playing video would hide it.
@MainActor
enum IPadTour {
    private static var isPrepared = false

    /// Decides what this launch shows, once, on an iPad.
    ///
    /// The planner shows the welcome card and every step when the tour never ran here and the
    /// launch counts as a first one. The tour is new on the iPad to everyone who has the app, so
    /// every iPad counts as new until its first tour; after it, only steps a later release
    /// changes come up.
    static func prepareAtLaunch() {
        guard !self.isPrepared, UIDevice.current.userInterfaceIdiom == .pad, !UITestConfig.isUITestMode else { return }
        self.isPrepared = true
        #if DEBUG
            IPadTourCheck.resetIfAsked()
        #endif
        AppTour.shared.prepareForLaunch(isFreshInstall: true)
    }

    /// Help → Specto Tour: the welcome card and every step again, from the first page of the tab
    /// on screen, where the tour shows.
    static func restart(router: AppRouter) {
        // Only where it shows: the menu offers it in a wide window, and could still be up as
        // the window narrows.
        guard PlayerBarPlace.shared.hasPlayerBar else { return }
        router.popToRoot(router.selectedTab)
        AppTour.shared.restart()
    }

    /// Whether the tour has something to show, now or once its control is on screen.
    static var isRunning: Bool {
        AppTour.shared.showsWelcome || !AppTour.shared.pending.isEmpty
    }

    /// Whether the window's top bar on `tab`'s first page is the one the tour points at: the
    /// tab on screen, at its first page, in a wide window, while the tour runs. Every page and
    /// the video's page draw a bar of their own; the tour takes one at a time, so one popover
    /// opens, and none of them is touched once the tour is over.
    static func anchorsTopBar(of tab: AppTab?, router: AppRouter) -> Bool {
        guard let tab, PlayerBarPlace.shared.hasPlayerBar, self.isRunning else { return false }
        return router.selectedTab == tab && router.path(for: tab).wrappedValue.isEmpty
    }
}

// MARK: - Modifiers

extension View {
    /// The Specto tour on an iPad: its welcome card, and when it waits (`IPadTour`). `isSheetUp`
    /// says one of the window's own sheets is up (sign-in, the ad-blocking offer).
    func iPadTour(isSheetUp: Bool) -> some View {
        self.modifier(IPadTourModifier(isSheetUp: isSheetUp))
    }

    /// One of the Mac's controls in the window's top bar, which the tour points at from the
    /// first page of `tab` (`IPadTour.anchorsTopBar`).
    func iPadTourAnchor(_ anchor: TourAnchor, onFirstPageOf tab: AppTab?) -> some View {
        self.modifier(IPadTopBarTourAnchor(anchor: anchor, tab: tab))
    }
}

// MARK: - IPadTopBarTourAnchor

private struct IPadTopBarTourAnchor: ViewModifier {
    let anchor: TourAnchor
    let tab: AppTab?

    @Environment(AppRouter.self) private var router

    func body(content: Content) -> some View {
        content.tourAnchor(self.anchor, isEnabled: IPadTour.anchorsTopBar(of: self.tab, router: self.router))
    }
}

// MARK: - IPadTourModifier

private struct IPadTourModifier: ViewModifier {
    let isSheetUp: Bool

    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase

    @State private var tour = AppTour.shared
    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var customization = PlayerBarCustomization.shared
    @State private var signOutFailure = IPadSignOutFailure.shared
    @State private var inbox = IPadNotificationsInbox.shared
    @State private var fullScreen = YouTubeVideoWindowController.shared
    /// The welcome card is on screen, until its sheet has gone: a step's popover can't open
    /// while the sheet is still on its way out.
    @State private var isWelcomeUp = false

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content
                .sheet(isPresented: self.showsWelcome) {
                    IPadTourWelcome(showMeAround: self.tour.beginSteps, skip: self.tour.skip)
                        .presentationSizing(.fitted)
                        .onAppear { self.isWelcomeUp = true }
                        .onDisappear { self.isWelcomeUp = false }
                }
                .onChange(of: self.isHeld || self.isWelcomeUp, initial: true) { _, isBlocked in
                    self.tour.isBlocked = isBlocked
                }
                .onChange(of: self.scenePhase, initial: true) { _, phase in
                    self.tour.isAppActive = phase == .active
                }
                .task {
                    IPadTour.prepareAtLaunch()
                    #if DEBUG
                        await IPadTourCheck.runIfAsked()
                    #endif
                }
        } else {
            content
        }
    }

    /// The welcome card, while nothing holds the tour, as the Mac's main window shows it.
    /// Closing it otherwise is Skip Tour, as on the Mac.
    private var showsWelcome: Binding<Bool> {
        Binding {
            self.tour.showsWelcome && !self.isHeld
        } set: { isPresented in
            if !isPresented, self.tour.showsWelcome {
                self.tour.skip()
            }
        }
    }

    /// What the tour waits for: a wide window at a tab's first page, started up, with no
    /// video's page, sheet or alert over it, and nothing playing.
    private var isHeld: Bool {
        !self.playerBarPlace.hasPlayerBar
            || self.authService.state == .initializing
            || self.router.isWatchPagePresented
            || self.fullScreen.isFullScreen
            || self.player.isPlaying
            || !self.router.path(for: self.router.selectedTab).wrappedValue.isEmpty
            || self.isSheetUp
            || self.customization.isPresented
            || self.signOutFailure.isPresented
            || self.inbox.isListOpen
    }
}

// MARK: - IPadTourWelcome

/// The tour's first card on iPad, as the Mac's (`TourWelcomeView`) is on the Mac: what Specto
/// is at a glance, then Show Me Around to have each control pointed out, or Skip Tour. It lists
/// what the iPad has.
private struct IPadTourWelcome: View {
    let showMeAround: () -> Void
    let skip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private struct Feature: Identifiable {
        let symbol: String
        let title: String
        var id: String {
            self.symbol
        }
    }

    private var features: [Feature] {
        [
            Feature(symbol: "quote.bubble", title: String(localized: "Lyrics")),
            // Chapters, not Picture in Picture: three tiles to a row cut that name short
            // (seen on the iPad, 2026-12-14).
            Feature(symbol: "list.bullet.rectangle", title: String(localized: "Chapters")),
            Feature(symbol: "airplayaudio", title: String(localized: "AirPlay")),
            Feature(symbol: "list.bullet", title: String(localized: "Queue")),
            Feature(symbol: "text.bubble", title: String(localized: "Comments")),
            Feature(symbol: "bubble.left.and.bubble.right", title: String(localized: "Live Chat")),
        ]
    }

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 10) {
                Text(String(localized: "Welcome to Specto"))
                    .font(.largeTitle.weight(.bold))
                Text(String(localized: "YouTube Music and YouTube in one app."))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            self.sources
                .opacity(self.appeared ? 1 : 0)
                .offset(y: self.appeared ? 0 : 8)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(self.features.enumerated()), id: \.element.id) { index, feature in
                    self.featureTile(feature)
                        .opacity(self.appeared ? 1 : 0)
                        .scaleEffect(self.appeared ? 1 : 0.9)
                        .animation(self.tileAnimation(index: index), value: self.appeared)
                }
            }

            VStack(spacing: 10) {
                Button(action: self.showMeAround) {
                    Text(String(localized: "Show Me Around"))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)

                Button(String(localized: "Skip Tour"), action: self.skip)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)

                Text(String(localized: "The tour takes under a minute. Find it again in the Help menu."))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 32)
        .padding(.bottom, 24)
        .frame(width: 480)
        .task {
            withAnimation(self.reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.3)) {
                self.appeared = true
            }
        }
    }

    /// YouTube Music and YouTube side by side, with the switch between them.
    private var sources: some View {
        HStack(spacing: 12) {
            self.sourceTile(symbol: "music.note", title: String(localized: "YouTube Music"))
            Image(systemName: "arrow.left.arrow.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
                .symbolEffect(.pulse, options: .repeating, isActive: !self.reduceMotion)
                .accessibilityHidden(true)
            self.sourceTile(symbol: "play.rectangle.fill", title: String(localized: "YouTube"))
        }
        .accessibilityElement(children: .combine)
    }

    private func sourceTile(symbol: String, title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(
                    LinearGradient(colors: [.red, .red.opacity(0.75)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            Text(title)
                .font(.callout.weight(.medium))
        }
        .frame(maxWidth: .infinity)
    }

    private func featureTile(_ feature: Feature) -> some View {
        HStack(spacing: 8) {
            Image(systemName: feature.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(feature.title)
                .font(.callout)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func tileAnimation(index: Int) -> Animation? {
        guard !self.reduceMotion else { return nil }
        return .spring(duration: 0.5, bounce: 0.3).delay(0.15 + Double(index) * 0.05)
    }
}

// MARK: - IPadTourCheck

#if DEBUG

    /// `-SpectoTourCheck <seconds>`, for checking the tour on an iPad nobody taps
    /// (docs/mobile.md): plans the tour as this iPad's first, leaves the welcome card up that
    /// long, then does Show Me Around and Next at each step, that long apart, logging each.
    /// Last, it forgets the tour again, so the next launch, the person's own, shows all of it.
    @MainActor
    enum IPadTourCheck {
        private static var seconds: Double? {
            let seconds = UserDefaults.standard.double(forKey: "SpectoTourCheck")
            return seconds > 0 ? seconds : nil
        }

        /// Before the launch's planning: the tour as if it never ran here, or with
        /// `-SpectoTourCheckStep <anchor>` only that step to show, with no welcome card.
        static func resetIfAsked() {
            guard self.seconds != nil else { return }
            self.forget()
            if let name = UserDefaults.standard.string(forKey: "SpectoTourCheckStep"),
               let anchor = TourAnchor(rawValue: name)
            {
                let store = TourProgressStore()
                store.lastVersion = .current()
                store.pending = [TourEntry(anchor: anchor)]
            }
        }

        static func runIfAsked() async {
            guard let seconds = self.seconds else { return }
            let tour = AppTour.shared
            do {
                try await Task.sleep(for: .seconds(seconds))
                // Whether the card is to show; while it's on screen it holds the tour itself.
                let welcome = tour.showsWelcome ? "up" : "not up"
                DiagnosticsLogger.ui.info("Test run: tour welcome card \(welcome, privacy: .public)")
                tour.beginSteps()
                for _ in 0 ..< 8 {
                    try await Task.sleep(for: .seconds(seconds))
                    guard let presented = tour.presented else {
                        let waiting = tour.pending.map(\.anchor.rawValue).joined(separator: ", ")
                        DiagnosticsLogger.ui.info("Test run: tour step none up, waiting: \(waiting, privacy: .public)")
                        break
                    }
                    DiagnosticsLogger.ui.info("Test run: tour step \(presented.anchor.rawValue, privacy: .public) up")
                    tour.advance()
                }
            } catch {
                // The run ended early; the tour is forgotten all the same.
            }
            Self.forget()
            DiagnosticsLogger.ui.info("Test run: tour forgotten for the next launch")
        }

        private static func forget() {
            let store = TourProgressStore()
            store.lastVersion = nil
            store.pending = []
            store.isWelcomePending = false
        }
    }

#endif
