import SwiftUI
import Testing
@testable import Specto

// MARK: - NavigationHistoryTests

/// Back and Forward (ADR-0052): Forward opens again what Back closed, until
/// the window goes somewhere new; and the paths Search puts back.
@Suite("NavigationHistory", .tags(.model))
@MainActor
struct NavigationHistoryTests {
    /// A stack's path, as a page view's state holds it.
    @MainActor
    private final class Stack {
        var path: [Int]
        let token = NavigationStackToken()

        init(_ path: [Int]) {
            self.path = path
            self.token.path = path
        }

        var binding: Binding<[Int]> {
            Binding(get: { self.path }, set: { self.path = $0 })
        }

        var action: NavigationSwipeBackAction {
            .popping(self.binding, isEmpty: \.isEmpty, removeLast: { $0.removeLast() }, stack: self.token)
        }

        /// A change the stack's own modifier reports.
        func set(_ path: [Int], in history: NavigationHistory) {
            self.path = path
            self.token.path = path
            history.stackPathDidChange()
        }
    }

    private func goBack(_ stack: Stack, in history: NavigationHistory) {
        history.goBack(with: stack.action)
        history.stackPathDidChange()
    }

    private func goForward(in history: NavigationHistory) {
        history.goForward()
        history.stackPathDidChange()
    }

    @Test("Forward stays when the page Back closed reads the path from before Back")
    func forwardSurvivesStalePathFromClosedPage() {
        let history = NavigationHistory()
        let stack = Stack([1])
        var readsPathFromBeforeBack = false
        // While a closed page leaves the window, SwiftUI gives its binding
        // the path it had before Back (seen with a playlist in Library).
        let pageBinding = Binding(
            get: { readsPathFromBeforeBack ? [1] : stack.path },
            set: { stack.path = $0 }
        )
        let action = NavigationSwipeBackAction.popping(
            pageBinding,
            isEmpty: \.isEmpty,
            removeLast: { $0.removeLast() },
            stack: stack.token
        )

        history.goBack(with: action)
        history.stackPathDidChange()
        readsPathFromBeforeBack = true
        history.revalidateForward()

        #expect(history.canGoForward)
        history.goForward()
        #expect(stack.path == [1])
    }

    @Test("Forward opens what Back closed, a page at a time")
    func forwardRetracesBack() {
        let history = NavigationHistory()
        let stack = Stack([1, 2])
        #expect(!history.canGoForward)

        self.goBack(stack, in: history)
        self.goBack(stack, in: history)
        #expect(stack.path.isEmpty)
        #expect(history.canGoForward)

        self.goForward(in: history)
        #expect(stack.path == [1])
        #expect(history.canGoForward)
        self.goForward(in: history)
        #expect(stack.path == [1, 2])
        #expect(!history.canGoForward)

        // Nothing left: Forward does nothing.
        self.goForward(in: history)
        #expect(stack.path == [1, 2])
    }

    @Test("A new page, or a pop to the first page, clears Forward")
    func newNavigationClearsForward() {
        let history = NavigationHistory()
        let stack = Stack([1])
        self.goBack(stack, in: history)
        #expect(history.canGoForward)
        stack.set([3], in: history)
        #expect(!history.canGoForward)
        self.goForward(in: history)
        #expect(stack.path == [3])

        let other = Stack([1, 2])
        self.goBack(other, in: history)
        #expect(history.canGoForward)
        // Picking the tab on screen again pops its stack.
        other.set([], in: history)
        #expect(!history.canGoForward)
    }

    @Test("Another section or source clears Forward")
    func clearForward() {
        let history = NavigationHistory()
        let stack = Stack([1])
        self.goBack(stack, in: history)
        history.clearForward()
        #expect(!history.canGoForward)
        self.goForward(in: history)
        #expect(stack.path.isEmpty)
    }

    @Test("A stack that left the screen can't go forward")
    func stackOffScreenIsStale() {
        let history = NavigationHistory()
        let stack = Stack([1])
        self.goBack(stack, in: history)
        #expect(history.canGoForward)
        stack.token.isOnScreen = false
        history.revalidateForward()
        #expect(!history.canGoForward)
        self.goForward(in: history)
        #expect(stack.path.isEmpty)
    }

    @Test("A stack that went away can't go forward")
    func goneStackIsStale() {
        let history = NavigationHistory()
        var path = [1]
        let binding = Binding(get: { path }, set: { path = $0 })
        var token: NavigationStackToken? = NavigationStackToken()
        if let token {
            history.goBack(with: .popping(binding, isEmpty: \.isEmpty, removeLast: { $0.removeLast() }, stack: token))
        }
        #expect(history.canGoForward)
        token = nil
        history.goForward()
        #expect(path.isEmpty)
        #expect(!history.canGoForward)
    }

    @Test("A page opened by a flag comes back while the stack stays where it was")
    func flagPageComesBack() {
        let history = NavigationHistory()
        var isPresented = true
        let action = NavigationSwipeBackAction(
            canGoBack: { isPresented },
            goBack: { isPresented = false },
            goForward: { isPresented = true }
        )
        history.goBack(with: action)
        #expect(!isPresented)
        #expect(history.canGoForward)
        history.goForward()
        #expect(isPresented)
        #expect(!history.canGoForward)

        // Opened again from its page: Forward has nothing to open.
        history.goBack(with: action)
        isPresented = true
        history.revalidateForward()
        #expect(!history.canGoForward)

        // A stack change under it makes the step stale.
        history.goBack(with: action)
        history.stackPathDidChange()
        #expect(!history.canGoForward)
    }

    @Test("Back from a page Forward can't bring back clears Forward")
    func backWithoutForwardClears() {
        let history = NavigationHistory()
        let stack = Stack([1])
        self.goBack(stack, in: history)
        #expect(history.canGoForward)
        var isPresented = true
        history.goBack(with: NavigationSwipeBackAction(canGoBack: { isPresented }, goBack: { isPresented = false }))
        #expect(!history.canGoForward)
    }

    @Test("Back does nothing where there's nothing to go back from")
    func backAtRoot() {
        let history = NavigationHistory()
        let stack = Stack([])
        self.goBack(stack, in: history)
        #expect(!history.canGoForward)
    }

    @Test("Search puts back a section's path once, to that section's stack")
    func searchWayBack() {
        let history = NavigationHistory()
        history.notePath([YouTubeRoute.channel(channelId: "UCa")], for: .youtube(.home))
        #expect(history.lastPath(for: .youtube(.home), as: [YouTubeRoute].self) == [.channel(channelId: "UCa")])
        #expect(history.lastPath(for: .youtube(.history), as: [YouTubeRoute].self) == nil)

        history.setPendingRestore([1, 2], for: .music(.home))
        #expect(history.takePendingRestore(for: .music(.explore), as: [Int].self) == nil)
        #expect(history.takePendingRestore(for: .music(.home), as: String.self) == nil)
        #expect(history.takePendingRestore(for: .music(.home), as: [Int].self) == [1, 2])
        #expect(history.takePendingRestore(for: .music(.home), as: [Int].self) == nil)

        // A path no stack took goes once another section is on screen.
        history.setPendingRestore([3], for: .music(.home))
        history.discardPendingRestore(unlessFor: .music(.home))
        history.discardPendingRestore(unlessFor: .music(.charts))
        #expect(history.takePendingRestore(for: .music(.home), as: [Int].self) == nil)

        #expect(NavigationStackKey.music(.home).restoresOnAppear)
        #expect(!NavigationStackKey.youtube(.home).restoresOnAppear)
    }
}
