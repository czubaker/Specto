import AppKit
import Foundation
import Testing
@testable import Specto

/// The Specto tour (ADR-0067): the whole tour once on the first launch, the
/// steps a release changed once after an update, and steps that wait for
/// their controls.
@Suite("Specto tour", .serialized)
@MainActor
struct AppTourTests {
    private let defaults: UserDefaults
    private let suiteName = "AppTourTests.\(UUID().uuidString)"

    init() throws {
        self.defaults = try #require(UserDefaults(suiteName: self.suiteName))
    }

    private func makeTour(steps: [TourStep] = TourCatalog.steps) -> AppTour {
        AppTour(store: TourProgressStore(defaults: self.defaults), presentationDelay: .zero, steps: { steps })
    }

    private func step(_ anchor: TourAnchor, revision: WhatsNew.Version? = nil) -> TourStep {
        TourStep(anchor: anchor, symbol: "circle", title: "Title", message: "Message", revision: revision)
    }

    /// The catalog before 1.14.0, when the player bar video's step told of
    /// Picture in Picture and the pinned window.
    private static var catalogBefore1140: [TourStep] {
        TourCatalog.steps.map { step in
            var step = step
            if step.anchor == .playerBarVideo {
                step.revision = "1.12.0"
            }
            return step
        }
    }

    /// The catalog before 1.13.0, which had no Shorts step.
    private static var catalogBefore1130: [TourStep] {
        catalogBefore1140.filter { $0.anchor != .shortsControls }
    }

    /// The catalog before 1.12.0, when the player bar video's step told of SponsorBlock.
    private static var catalogBefore1120: [TourStep] {
        catalogBefore1130.map { step in
            var step = step
            if step.anchor == .playerBarVideo {
                step.revision = "1.8.0"
            }
            return step
        }
    }

    /// The catalog before 1.11.0, when the channel filters' chips took the glass look.
    private static var catalogBefore1110: [TourStep] {
        catalogBefore1120.map { step in
            var step = step
            if step.anchor == .channelFilters {
                step.revision = "1.8.1"
            }
            return step
        }
    }

    /// The catalog as 1.4.0 and 1.5.0 shipped it: the account menu's step at
    /// 1.4.0, before Move Library moved it to 1.6.0.
    private static var catalogBefore160: [TourStep] {
        catalogBefore1110.map { step in
            var step = step
            if step.anchor == .accountMenu {
                step.revision = "1.4.0"
            }
            return step
        }
    }

    /// The catalog as 1.6.0 and 1.7.0 shipped it: the account menu's step at
    /// 1.6.0, before the Lighter Video Player moved it to 1.8.0, and the
    /// player bar's unchanged, before the Volume Slider and Watch Later in
    /// Save to Playlist, and its video slot at 1.7.0, before Close Video
    /// moved it to 1.8.0.
    private static var catalogBefore180: [TourStep] {
        catalogBefore1110.map { step in
            var step = step
            switch step.anchor {
            case .accountMenu: step.revision = "1.6.0"
            case .playerBarVideo: step.revision = "1.7.0"
            default: break
            }
            if step.anchor == .playerBar {
                step.revision = nil
            }
            return step
        }
    }

    /// The catalog as 1.8.0 through 1.9.0 shipped it: the player bar's step at
    /// 1.8.0, before Share in the YouTube Music bar moved it to 1.10.0, and the
    /// source switch's and the tabs' unchanged, before the two arrows and the
    /// pages YouTube's tabs keep.
    private static var catalogBefore1100: [TourStep] {
        catalogBefore1110.map { step in
            var step = step
            switch step.anchor {
            case .playerBar: step.revision = "1.8.0"
            case .sourceSwitch, .tabs: step.revision = nil
            default: break
            }
            return step
        }
    }

    /// Waits for the tour's deferred presentation to settle.
    private func settle() async {
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        try? await Task.sleep(for: .milliseconds(20))
    }

    // MARK: Planner

    @Test("The first launch shows the welcome card and every step")
    func firstLaunchShowsEverything() {
        let steps = [self.step(.sourceSwitch), self.step(.search, revision: "1.2.0")]
        let plan = TourPlanner.plan(current: "1.4.0", history: .init(isFreshInstall: true), steps: steps)
        #expect(plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .sourceSwitch), TourEntry(anchor: .search)])
        #expect(plan.lastVersion == "1.4.0")
    }

    @Test("Someone who used Specto before the tour isn't shown it, only later changes")
    func existingUserSeesOnlyLaterChanges() {
        let steps = [
            self.step(.sourceSwitch),
            self.step(.tabs, revision: "1.3.0"),
            self.step(.search, revision: "1.4.0"),
            self.step(.playerBar, revision: "1.5.0"),
        ]
        let plan = TourPlanner.plan(current: "1.4.0", history: .init(lastPresentedWhatsNew: "1.3.2"), steps: steps)
        #expect(!plan.showsWelcome)
        // 1.3.0's change came before the release they ran; 1.5.0's isn't out.
        #expect(plan.pending == [TourEntry(anchor: .search, changedIn: "1.4.0")])
        #expect(plan.lastVersion == "1.4.0")
    }

    @Test("An update shows the steps changed since the release last run, and keeps what was waiting")
    func updateShowsChangedSteps() {
        let steps = [self.step(.sourceSwitch), self.step(.search, revision: "1.6.0"), self.step(.playerBar)]
        let waiting = [TourEntry(anchor: .playerBar)]
        let plan = TourPlanner.plan(current: "1.6.1", history: .init(lastVersion: "1.5.0", pending: waiting), steps: steps)
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .playerBar), TourEntry(anchor: .search, changedIn: "1.6.0")])
        #expect(plan.lastVersion == "1.6.1")

        // The next launch of the same release adds nothing.
        let again = TourPlanner.plan(current: "1.6.1", history: .init(lastVersion: plan.lastVersion), steps: steps)
        #expect(again.pending.isEmpty)
    }

    @Test("Going back to an older release keeps the newer one as the last run")
    func downgradeKeepsNewerVersion() {
        let plan = TourPlanner.plan(
            current: "1.4.0",
            history: .init(lastVersion: "1.5.0"),
            steps: [self.step(.search, revision: "1.5.0")]
        )
        #expect(plan.pending.isEmpty)
        #expect(plan.lastVersion == "1.5.0")
    }

    @Test("Entries survive storage")
    func entryStorageRoundTrip() {
        for entry in [TourEntry(anchor: .tabs), TourEntry(anchor: .playerBar, changedIn: "1.5.2")] {
            #expect(TourEntry(storageValue: entry.storageValue) == entry)
        }
        #expect(TourEntry(storageValue: "unknownAnchor") == nil)
    }

    @Test("An update from 1.4.0 adds the Guest's inbox, which waits for the Guest")
    func updateFrom140ShowsGuestInbox() {
        let plan = TourPlanner.plan(
            current: "1.5.0",
            history: .init(lastVersion: "1.4.0"),
            steps: TourCatalog.steps
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .guestNotifications, changedIn: "1.5.0")])
        #expect(TourCatalog.step(for: .guestNotifications)?.revision == "1.5.0")
    }

    @Test("An update from 1.5.0 shows the account menu again, for Move Library")
    func updateFrom150ShowsMoveLibrary() {
        let plan = TourPlanner.plan(
            current: "1.6.0",
            history: .init(lastVersion: "1.5.0"),
            steps: Self.catalogBefore180
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .accountMenu, changedIn: "1.6.0")])
        #expect(TourCatalog.step(for: .accountMenu)?.message.contains("move your library") == true)

        // Someone coming from 1.4.0 sees it once, with the Guest's inbox.
        let fromOlder = TourPlanner.plan(current: "1.6.0", history: .init(lastVersion: "1.4.0"), steps: Self.catalogBefore180)
        #expect(fromOlder.pending == [
            TourEntry(anchor: .accountMenu, changedIn: "1.6.0"),
            TourEntry(anchor: .guestNotifications, changedIn: "1.5.0"),
        ])
    }

    @Test("An update from 1.6.0 shows the player bar's video slot")
    func updateFrom160ShowsVideoSlot() {
        let plan = TourPlanner.plan(
            current: "1.7.0",
            history: .init(lastVersion: "1.6.0"),
            steps: Self.catalogBefore180
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .playerBarVideo, changedIn: "1.7.0")])
        let step = TourCatalog.step(for: .playerBarVideo)
        // It names the setting, so someone who'd rather keep the pop-out
        // window knows where to choose it.
        #expect(step?.message.contains("Settings") == true)
        // The step comes right after the player bar's own.
        let anchors = TourCatalog.steps.map(\.anchor)
        #expect(anchors.firstIndex(of: .playerBarVideo) == anchors.firstIndex(of: .playerBar).map { $0 + 1 })
    }

    @Test("An update from 1.7.0 shows the account menu, the player bar, and the video slot's Close Video again")
    func updateFrom170ShowsLighterPlayer() {
        let plan = TourPlanner.plan(
            current: "1.8.0",
            history: .init(lastVersion: "1.7.0"),
            steps: Self.catalogBefore1100
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [
            TourEntry(anchor: .accountMenu, changedIn: "1.8.0"),
            TourEntry(anchor: .playerBar, changedIn: "1.8.0"),
            TourEntry(anchor: .playerBarVideo, changedIn: "1.8.0"),
        ])
        // The video slot's step says where Close Video went.
        let videoSlot = TourCatalog.step(for: .playerBarVideo, in: Self.catalogBefore1120)
        #expect(videoSlot?.revision == "1.8.0")
        #expect(videoSlot?.message.contains("Close Video") == true)
        // The account menu's step names the new setting and where it is.
        let accountMenu = TourCatalog.step(for: .accountMenu)
        #expect(accountMenu?.revision == "1.8.0")
        #expect(accountMenu?.message.contains("Settings › YouTube also has a lighter video player") == true)
        // The player bar's step points at the Volume Slider item and says
        // Save to Playlist now starts with Watch Later.
        let playerBar = TourCatalog.step(for: .playerBar, in: Self.catalogBefore1100)
        #expect(playerBar?.revision == "1.8.0")
        #expect(playerBar?.message.contains("volume slider") == true)
        #expect(playerBar?.message.contains("Save to Playlist starts with Watch Later") == true)

        // Someone coming from 1.6.0 sees the video slot's step once, as it
        // is now.
        let fromOlder = TourPlanner.plan(current: "1.8.0", history: .init(lastVersion: "1.6.0"), steps: Self.catalogBefore1100)
        #expect(fromOlder.pending == [
            TourEntry(anchor: .accountMenu, changedIn: "1.8.0"),
            TourEntry(anchor: .playerBar, changedIn: "1.8.0"),
            TourEntry(anchor: .playerBarVideo, changedIn: "1.8.0"),
        ])
    }

    @Test("An update from 1.8.0 shows a channel's filter chip, which waits for a channel with memberships")
    func updateFrom180ShowsChannelFilters() {
        let plan = TourPlanner.plan(
            current: "1.8.1",
            history: .init(lastVersion: "1.8.0"),
            steps: Self.catalogBefore1110
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .channelFilters, changedIn: "1.8.1")])
        // It says how to see every video again.
        #expect(TourCatalog.step(for: .channelFilters)?.message.contains("Pick the filter again") == true)

        // A later minor release still owes it to someone on 1.8.0.
        let later = TourPlanner.plan(current: "1.9.0", history: .init(lastVersion: "1.8.0"), steps: Self.catalogBefore1110)
        #expect(later.pending == [TourEntry(anchor: .channelFilters, changedIn: "1.8.1")])
    }

    @Test("An update from 1.9.0 shows the source switch's two arrows, the tabs that keep their pages, and the player bar again for Share")
    func updateFrom190ShowsSourceSwitchAndPlayerBarShare() {
        let plan = TourPlanner.plan(
            current: "1.10.0",
            history: .init(lastVersion: "1.9.0"),
            steps: Self.catalogBefore1110
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [
            TourEntry(anchor: .sourceSwitch, changedIn: "1.10.0"),
            TourEntry(anchor: .tabs, changedIn: "1.10.0"),
            TourEntry(anchor: .playerBar, changedIn: "1.10.0"),
            TourEntry(anchor: .homeCategories, changedIn: "1.10.0"),
        ])
        // The tabs' step says YouTube's keep their pages, and how to get a
        // tab's first page.
        let tabs = TourCatalog.step(for: .tabs)
        #expect(tabs?.message.contains("a tab keeps the page you left it on") == true)
        #expect(tabs?.message.contains("click it again for its first page") == true)
        // Home's category buttons say how to get the recommendations back,
        // and where the old rows are.
        let categories = TourCatalog.step(for: .homeCategories)
        #expect(categories?.message.contains("All to bring them back") == true)
        #expect(categories?.message.contains("Settings › YouTube › Home") == true)
        // The step points at the button with the button's own symbol.
        #expect(TourCatalog.step(for: .sourceSwitch)?.symbol == AppSource.switchSymbol)
        let playerBar = TourCatalog.step(for: .playerBar)
        #expect(playerBar?.message.contains("like Share") == true)
        // It still says what 1.8.0 brought, for someone coming from before it.
        #expect(playerBar?.message.contains("volume slider") == true)
        #expect(playerBar?.message.contains("Save to Playlist starts with Watch Later") == true)

        // Someone on 1.8.0 sees both once, with the channel filters.
        let fromOlder = TourPlanner.plan(current: "1.10.0", history: .init(lastVersion: "1.8.0"), steps: Self.catalogBefore1110)
        #expect(fromOlder.pending == [
            TourEntry(anchor: .sourceSwitch, changedIn: "1.10.0"),
            TourEntry(anchor: .tabs, changedIn: "1.10.0"),
            TourEntry(anchor: .playerBar, changedIn: "1.10.0"),
            TourEntry(anchor: .homeCategories, changedIn: "1.10.0"),
            TourEntry(anchor: .channelFilters, changedIn: "1.8.1"),
        ])
    }

    @Test("An update from 1.13.0 shows the player bar video's step again, for Picture in Picture")
    func updateFrom1130ShowsPictureInPicture() {
        let plan = TourPlanner.plan(
            current: "1.14.0",
            history: .init(lastVersion: "1.13.0"),
            steps: TourCatalog.steps
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .playerBarVideo, changedIn: "1.14.0")])
        let step = TourCatalog.step(for: .playerBarVideo)
        #expect(step?.message.contains("Enter Picture in Picture") == true)
        #expect(step?.message.contains("Float on Top") == true)
        // It still says what 1.12.0 brought.
        #expect(step?.message.contains("SponsorBlock") == true)
    }

    @Test("An update from 1.12.0 shows the Shorts step, which waits for a short on screen")
    func updateFrom1120ShowsShorts() {
        let plan = TourPlanner.plan(
            current: "1.13.0",
            history: .init(lastVersion: "1.12.0"),
            steps: Self.catalogBefore1140
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .shortsControls, changedIn: "1.13.0")])
        // It says a short waits to be asked for.
        #expect(TourCatalog.step(for: .shortsControls)?.message.contains("A short starts when you ask for one") == true)
    }

    @Test("An update from 1.11.0 shows the player bar video's step again, for SponsorBlock")
    func updateFrom1110ShowsSponsorBlock() {
        let plan = TourPlanner.plan(
            current: "1.12.0",
            history: .init(lastVersion: "1.11.0"),
            steps: Self.catalogBefore1130
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .playerBarVideo, changedIn: "1.12.0")])
        let step = TourCatalog.step(for: .playerBarVideo)
        #expect(step?.message.contains("SponsorBlock") == true)
        // It still says what 1.8.0 brought.
        #expect(step?.message.contains("Close Video") == true)
    }

    @Test("An update from 1.10.0 shows the channel filters' chips again, in their glass look")
    func updateFrom1100ShowsChannelFilters() {
        let plan = TourPlanner.plan(
            current: "1.11.0",
            history: .init(lastVersion: "1.10.0"),
            steps: Self.catalogBefore1120
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == [TourEntry(anchor: .channelFilters, changedIn: "1.11.0")])
    }

    @Test("An update from 1.3.2 shows the new account menu and the Guest's History")
    func updateFrom132ShowsAccountMenuAndGuestHistory() {
        let changed = [
            TourEntry(anchor: .accountMenu, changedIn: "1.4.0"),
            TourEntry(anchor: .guestHistory, changedIn: "1.4.0"),
        ]
        // 1.3.2 had no tour: the What's New they saw stands in for the
        // release they ran.
        let plan = TourPlanner.plan(
            current: "1.4.0",
            history: .init(lastPresentedWhatsNew: "1.3.2"),
            steps: Self.catalogBefore160
        )
        #expect(!plan.showsWelcome)
        #expect(plan.pending == changed)
        #expect(plan.lastVersion == "1.4.0")

        // A later 1.4 release still owes them to someone who skipped 1.4.0.
        let later = TourPlanner.plan(
            current: "1.4.1",
            history: .init(lastPresentedWhatsNew: "1.3.2"),
            steps: Self.catalogBefore160
        )
        #expect(later.pending == changed)

        // Someone already on 1.4.0 isn't shown them again.
        let again = TourPlanner.plan(current: "1.4.1", history: .init(lastVersion: "1.4.0"), steps: Self.catalogBefore160)
        #expect(again.pending.isEmpty)
    }

    @Test("Every control has exactly one step")
    func catalogCoversEveryAnchorOnce() {
        let anchors = TourCatalog.steps.map(\.anchor)
        #expect(anchors.count == Set(anchors).count)
        #expect(Set(anchors) == Set(TourAnchor.allCases))
    }

    // MARK: Running the tour

    @Test("A first launch counts this release's What's New as seen")
    func firstLaunchMarksWhatsNewPresented() {
        let tour = self.makeTour()
        let whatsNewStore = WhatsNewVersionStore(defaults: self.defaults)
        tour.prepareForLaunch(isFreshInstall: true, currentVersion: "1.4.0", whatsNewStore: whatsNewStore)
        #expect(tour.showsWelcome)
        #expect(whatsNewStore.hasPresented("1.4.0"))
    }

    @Test("Steps run in the catalog's order, only for controls on screen, and the rest wait")
    func stepsRunInOrderAndWaitForControls() async {
        let tour = self.makeTour()
        tour.prepareForLaunch(
            isFreshInstall: true,
            currentVersion: "1.4.0",
            whatsNewStore: WhatsNewVersionStore(defaults: self.defaults)
        )
        tour.mount(.search)
        tour.mount(.tabs)
        await self.settle()
        // The welcome card is up: no popover yet.
        #expect(tour.presented == nil)

        tour.beginSteps()
        await self.settle()
        #expect(tour.presented?.anchor == .tabs)
        #expect(tour.remainingOnScreen == 2)

        tour.advance()
        await self.settle()
        #expect(tour.presented?.anchor == .search)
        #expect(tour.shownInRun == 1)
        // The last step on screen still offers Skip Tour: others are waiting.
        #expect(tour.remainingOnScreen == 1)
        #expect(tour.canSkip)

        tour.popoverDidClose(for: .search)
        await self.settle()
        #expect(tour.presented == nil)

        // The player bar's step waits for the bar, across launches too.
        let stored = TourProgressStore(defaults: self.defaults).pending.map(\.anchor)
        #expect(Set(stored) == [
            .sourceSwitch, .accountMenu, .playerBar, .playerBarVideo, .guestHistory, .guestNotifications, .channelFilters,
            .homeCategories, .shortsControls,
        ])

        tour.mount(.playerBar)
        await self.settle()
        #expect(tour.presented?.anchor == .playerBar)
    }

    @Test("After the update to 1.4.0 the account menu says what changed, and History waits for the Guest")
    func updateTo140RunsAccountMenuThenGuestHistory() async {
        let whatsNewStore = WhatsNewVersionStore(defaults: self.defaults)
        whatsNewStore.markPresented("1.3.2")
        let tour = self.makeTour(steps: Self.catalogBefore160)
        tour.prepareForLaunch(isFreshInstall: false, currentVersion: "1.4.0", whatsNewStore: whatsNewStore)
        #expect(!tour.showsWelcome)

        // The toolbar is on screen; the Clear History button isn't.
        for anchor in [TourAnchor.sourceSwitch, .tabs, .search, .accountMenu] {
            tour.mount(anchor)
        }
        await self.settle()
        let accountMenu = TourEntry(anchor: .accountMenu, changedIn: "1.4.0")
        #expect(tour.presented == accountMenu)
        // Its popover reads "New in 1.4".
        #expect(accountMenu.changedIn?.shortDescription == "1.4")

        tour.advance()
        await self.settle()
        #expect(tour.presented == nil)
        #expect(TourProgressStore(defaults: self.defaults).pending == [TourEntry(anchor: .guestHistory, changedIn: "1.4.0")])

        // The Guest opens History with something in it.
        tour.mount(.guestHistory)
        await self.settle()
        #expect(tour.presented == TourEntry(anchor: .guestHistory, changedIn: "1.4.0"))
        tour.advance()
        await self.settle()
        #expect(TourProgressStore(defaults: self.defaults).pending.isEmpty)

        // The next launch of 1.4.0 shows nothing more.
        let next = self.makeTour(steps: Self.catalogBefore160)
        next.prepareForLaunch(isFreshInstall: false, currentVersion: "1.4.0", whatsNewStore: whatsNewStore)
        #expect(next.pending.isEmpty)
    }

    @Test("A tour of one step offers no Skip Tour")
    func singleStepOffersNoSkip() async {
        let tour = self.makeTour(steps: [self.step(.search)])
        tour.restart()
        tour.beginSteps()
        tour.mount(.search)
        await self.settle()
        #expect(tour.presented?.anchor == .search)
        #expect(!tour.canSkip)
    }

    @Test("Skip Tour drops every step, including those waiting for their controls")
    func skipDropsEverything() async {
        let tour = self.makeTour()
        tour.prepareForLaunch(
            isFreshInstall: true,
            currentVersion: "1.4.0",
            whatsNewStore: WhatsNewVersionStore(defaults: self.defaults)
        )
        tour.skip()
        tour.mount(.playerBar)
        await self.settle()
        #expect(!tour.showsWelcome)
        #expect(tour.presented == nil)
        #expect(TourProgressStore(defaults: self.defaults).pending.isEmpty)
    }

    @Test("A sheet or the command bar holds the tour, and a control that goes away keeps its step")
    func blockingAndUnmountingKeepTheStep() async {
        let tour = self.makeTour()
        tour.restart()
        tour.beginSteps()
        tour.mount(.search)
        await self.settle()
        #expect(tour.presented?.anchor == .search)

        tour.isBlocked = true
        #expect(tour.presented == nil)
        tour.isBlocked = false
        await self.settle()
        #expect(tour.presented?.anchor == .search)

        tour.unmount(.search)
        #expect(tour.presented == nil)
        #expect(tour.pending.contains(TourEntry(anchor: .search)))
        tour.mount(.search)
        await self.settle()
        #expect(tour.presented?.anchor == .search)
    }

    @Test("Switching to another app holds the tour, and the popover's step comes back")
    func switchingAppsKeepsTheStep() async {
        let tour = self.makeTour()
        tour.restart()
        tour.beginSteps()
        tour.mount(.search)
        await self.settle()
        #expect(tour.presented?.anchor == .search)

        tour.isAppActive = false
        #expect(tour.presented == nil)
        // The popover closes for the switch only after Specto hears of it.
        tour.popoverDidClose(for: .search)
        tour.mount(.tabs)
        await self.settle()
        #expect(tour.presented == nil)
        #expect(tour.shownInRun == 0)
        #expect(tour.pending.contains(TourEntry(anchor: .search)))

        // Back in Specto, the interrupted step comes back first, though the
        // tabs come before it in the catalog.
        tour.isAppActive = true
        await self.settle()
        #expect(tour.presented?.anchor == .search)
        #expect(tour.remainingOnScreen == 2)

        tour.advance()
        await self.settle()
        #expect(tour.presented?.anchor == .tabs)
    }

    @Test("A tour run again starts in the catalog's order, not at a step an earlier run left")
    func restartForgetsTheInterruptedStep() async {
        let tour = self.makeTour()
        tour.restart()
        tour.beginSteps()
        tour.mount(.search)
        await self.settle()
        #expect(tour.presented?.anchor == .search)
        tour.isAppActive = false
        tour.skip()
        tour.isAppActive = true

        tour.restart()
        tour.beginSteps()
        tour.mount(.tabs)
        await self.settle()
        #expect(tour.presented?.anchor == .tabs)
    }

    @Test("The tour hears when Specto stops and starts being the active app")
    func followsAppActivation() {
        let center = NotificationCenter()
        let tour = self.makeTour()
        tour.followAppActivation(notificationCenter: center, isActiveNow: { false })
        // A launch that doesn't come to the front holds the tour from the start.
        center.post(name: NSApplication.didFinishLaunchingNotification, object: nil)
        #expect(!tour.isAppActive)
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(tour.isAppActive)
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        #expect(!tour.isAppActive)
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(tour.isAppActive)
    }

    @Test("Quitting with the welcome card up brings it back, not the popovers")
    func unansweredWelcomeComesBack() async {
        let whatsNewStore = WhatsNewVersionStore(defaults: self.defaults)
        self.makeTour().prepareForLaunch(isFreshInstall: true, currentVersion: "1.4.0", whatsNewStore: whatsNewStore)

        // The next launch, with the card never answered.
        let tour = self.makeTour()
        tour.prepareForLaunch(isFreshInstall: false, currentVersion: "1.4.0", whatsNewStore: whatsNewStore)
        tour.mount(.search)
        await self.settle()
        #expect(tour.showsWelcome)
        #expect(tour.presented == nil)

        tour.beginSteps()
        await self.settle()
        #expect(tour.presented?.anchor == .search)

        // Answered: a later launch doesn't bring it back.
        let later = self.makeTour()
        later.prepareForLaunch(isFreshInstall: false, currentVersion: "1.4.0", whatsNewStore: whatsNewStore)
        #expect(!later.showsWelcome)
    }

    @Test("Help → Specto Tour runs every step again")
    func restartRunsEverything() {
        let tour = self.makeTour()
        tour.prepareForLaunch(
            isFreshInstall: false,
            currentVersion: "1.4.0",
            whatsNewStore: WhatsNewVersionStore(defaults: self.defaults)
        )
        #expect(!tour.showsWelcome)
        #expect(tour.pending.isEmpty)

        tour.restart()
        #expect(tour.showsWelcome)
        #expect(tour.pending.count == TourAnchor.allCases.count)
    }
}
