import SwiftUI
import UIKit

// MARK: - BackSwipeKeeper

/// Keeps the swipe from the screen's left edge going back on a page that hides its navigation
/// bar.
///
/// UIKit lets that swipe begin only while the bar and its Back button are there: on a page
/// without the bar a swipe from the edge did nothing (seen in the simulator, 2026-12-11). While
/// the page is on screen this answers for the navigation controller's own recognizer instead,
/// so the swipe is UIKit's, with the page following the finger, and it gives the recognizer
/// back as it was when the page leaves.
private struct BackSwipeKeeper: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_: Controller, context _: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        private weak var recognizer: UIGestureRecognizer?
        private weak var formerDelegate: UIGestureRecognizerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let recognizer = self.navigationController?.interactivePopGestureRecognizer,
                  recognizer.delegate !== self
            else { return }
            self.recognizer = recognizer
            self.formerDelegate = recognizer.delegate
            recognizer.delegate = self
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let recognizer = self.recognizer, recognizer.delegate === self else { return }
            recognizer.delegate = self.formerDelegate
            self.recognizer = nil
        }

        /// Only with a page to go back to: on the stack's first page the swipe would begin a
        /// transition to nowhere and leave the stack deaf to touches.
        func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
            (self.navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

extension View {
    /// For a pushed page without a navigation bar: a swipe from the left edge still goes back.
    func keepsBackSwipe(_ keeps: Bool = true) -> some View {
        self.background {
            if keeps {
                BackSwipeKeeper()
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }
}
