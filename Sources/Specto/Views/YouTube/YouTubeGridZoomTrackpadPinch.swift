import AppKit
import SwiftUI

// MARK: - YouTubeGridZoomTrackpadPinch

/// A pinch on the trackpad steps the grid zoom, over the view this sits
/// behind (`youtubeGridZoomPinch`).
///
/// It watches the app's magnify events and lets every one through untouched,
/// so nothing else that reads a pinch loses it, and scrolling, which is
/// another kind of event, is as it was.
struct YouTubeGridZoomTrackpadPinch: NSViewRepresentable {
    let isEnabled: Bool

    func makeNSView(context _: Context) -> TargetView {
        let view = TargetView()
        view.isEnabled = self.isEnabled
        return view
    }

    func updateNSView(_ view: TargetView, context _: Context) {
        view.isEnabled = self.isEnabled
    }

    final class TargetView: NSView {
        var isEnabled = false {
            didSet {
                if !self.isEnabled {
                    self.steps.end()
                }
            }
        }

        private var monitor: Any?
        private var steps = YouTubeGridZoomPinchSteps()
        /// The pinch's size so far: 1 where it began, plus what each event added.
        private var magnification: CGFloat = 1

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if self.window == nil {
                self.removeMonitor()
            } else if self.monitor == nil {
                self.monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                    self?.handle(event)
                    return event
                }
            }
        }

        private func removeMonitor() {
            if let monitor = self.monitor {
                NSEvent.removeMonitor(monitor)
            }
            self.monitor = nil
            self.steps.end()
        }

        /// Never hit: clicks and scrolls go to the page in front.
        override func hitTest(_: NSPoint) -> NSView? {
            nil
        }

        private func handle(_ event: NSEvent) {
            if event.phase.contains(.began) {
                self.steps.end()
                self.magnification = 1
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                self.steps.end()
                self.magnification = 1
                return
            }
            guard self.isEnabled,
                  let window = self.window, event.window === window,
                  // A sheet or a popover over the page takes the pinch with it.
                  window.attachedSheet == nil,
                  !self.isHiddenOrHasHiddenAncestor,
                  self.bounds.contains(self.convert(event.locationInWindow, from: nil))
            else {
                return
            }
            self.magnification = max(0.05, self.magnification + event.magnification)
            YouTubeGridZoom.apply(self.steps.step(magnification: self.magnification))
        }
    }
}
