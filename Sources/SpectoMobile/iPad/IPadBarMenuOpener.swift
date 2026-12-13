#if DEBUG
    import UIKit

    // MARK: - IPadBarMenuOpener

    /// Opens and closes the player bar's menus on an iPad nobody taps (`-SpectoOpenBarMenu`). A
    /// SwiftUI menu is a UIKit button on iPadOS: performing its primary action opens its menu from
    /// the button, as a tap does.
    @MainActor
    enum IPadBarMenuOpener {
        /// Opens the bar's `place`th menu from the right (1 is the rightmost), and says which.
        static func open(fromRight place: Int) async -> String {
            let buttons = self.barMenuButtons()
            guard place >= 1, place <= buttons.count else {
                return "the bar has \(buttons.count) menus, none at \(place) from the right"
            }
            let (button, frame) = buttons[buttons.count - place]
            let before = self.menuViews()
            button.performPrimaryAction()
            try? await Task.sleep(for: .milliseconds(800))
            let opened = !self.menuViews().subtracting(before).isEmpty
            return "menu \(place) from the right, at \(frame): \(opened ? "open" : "did not open")"
        }

        /// Closes whatever menu is open, as a tap outside it does.
        static func closeMenus() -> String {
            var closed = 0
            for view in self.windows.flatMap(self.allViews) {
                for case let interaction as UIContextMenuInteraction in view.interactions {
                    interaction.dismissMenu()
                    closed += 1
                }
            }
            return "asked \(closed) menus to close"
        }

        /// The buttons along the bottom of the screen that open a menu, left to right, of the bar on
        /// top.
        private static func barMenuButtons() -> [(UIControl, CGRect)] {
            self.windows.flatMap { window in
                self.allViews(window).compactMap { view -> (UIControl, CGRect)? in
                    guard let control = view as? UIControl, !view.isHidden,
                          view.interactions.contains(where: { $0 is UIContextMenuInteraction })
                    else { return nil }
                    let frame = view.convert(view.bounds, to: window)
                    guard frame.minY >= window.bounds.height * 0.85 else { return nil }
                    // The one on top: over the video's page, the tabs' bar lies under the page's.
                    let center = CGPoint(x: frame.midX, y: frame.midY)
                    return window.hitTest(center, with: nil)?.isDescendant(of: view) == true ? (control, frame) : nil
                }
            }
            .sorted { $0.1.minX < $1.1.minX }
        }

        private static var windows: [UIWindow] {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
        }

        /// The class names of the visible views that only an open menu shows.
        private static func menuViews() -> Set<String> {
            Set(self.windows.flatMap(self.allViews).compactMap { view in
                let name = String(describing: type(of: view))
                guard name.contains("ContextMenu"), !view.isHidden, view.alpha > 0 else { return nil }
                return name
            })
        }

        private static func allViews(_ root: UIView) -> [UIView] {
            [root] + root.subviews.flatMap(self.allViews)
        }
    }
#endif
