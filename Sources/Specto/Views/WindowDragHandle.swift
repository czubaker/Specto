import AppKit
import SwiftUI

// MARK: - WindowDragHandle

/// Native region that moves its containing window when dragged.
///
/// Use this only over noninteractive content. SwiftUI and WebKit views can
/// consume mouse events before `isMovableByWindowBackground` sees them, so this
/// view starts the AppKit window drag directly.
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView {
        WindowDragNSView()
    }

    func updateNSView(_: NSView, context _: Context) {}
}

// MARK: - WindowDragNSView

private final class WindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool {
        false
    }

    /// The first click can move a floating window without activating it first.
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize":
                self.window?.miniaturize(nil)
            case "None":
                break
            default:
                self.window?.performZoom(nil)
            }
        } else {
            self.window?.performDrag(with: event)
        }
    }
}

// MARK: - WindowMoveBlocker

/// Keeps its window still while the pointer is over it. A slider in the title
/// bar strip moved the window along with its knob, since AppKit starts a
/// window drag from anywhere in that strip.
///
/// Place it behind the control; it never takes clicks itself.
struct WindowMoveBlocker: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView {
        WindowMoveBlockerView()
    }

    func updateNSView(_: NSView, context _: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator _: ()) {
        (nsView as? WindowMoveBlockerView)?.releaseWindow()
    }
}

// MARK: - WindowMoveBlockerView

private final class WindowMoveBlockerView: NSView {
    /// The window this view made unmovable, to give its movability back.
    private weak var blockedWindow: NSWindow?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in self.trackingAreas {
            self.removeTrackingArea(area)
        }
        self.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with _: NSEvent) {
        guard let window = self.window, window.isMovable else { return }
        window.isMovable = false
        self.blockedWindow = window
    }

    override func mouseExited(with _: NSEvent) {
        self.releaseWindow()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== self.window {
            self.releaseWindow()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func releaseWindow() {
        self.blockedWindow?.isMovable = true
        self.blockedWindow = nil
    }
}

// MARK: - TrafficLightsFrame

/// Where a window's traffic lights are, in its content's top-left coordinates.
struct TrafficLightsFrame: Equatable {
    /// The vertical center of the buttons.
    let midY: CGFloat
    /// The trailing edge of the last button.
    let maxX: CGFloat
    /// The gap between two buttons.
    let spacing: CGFloat
}

// MARK: - TrafficLightsReader

/// Reports where the window's traffic lights are, and again when the window
/// lays them out anew (a toolbar change moves them).
struct TrafficLightsReader: NSViewRepresentable {
    let onChange: (TrafficLightsFrame) -> Void

    func makeNSView(context _: Context) -> NSView {
        let view = TrafficLightsReaderView()
        view.onChange = self.onChange
        return view
    }

    func updateNSView(_ nsView: NSView, context _: Context) {
        (nsView as? TrafficLightsReaderView)?.onChange = self.onChange
        (nsView as? TrafficLightsReaderView)?.report()
    }
}

// MARK: - TrafficLightsReaderView

private final class TrafficLightsReaderView: NSView {
    var onChange: ((TrafficLightsFrame) -> Void)?
    private var lastReported: TrafficLightsFrame?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.report()
    }

    override func layout() {
        super.layout()
        self.report()
    }

    func report() {
        guard let window = self.window,
              let close = window.standardWindowButton(.closeButton),
              let zoom = window.standardWindowButton(.zoomButton),
              let minimize = window.standardWindowButton(.miniaturizeButton),
              let contentView = window.contentView
        else { return }
        let closeFrame = contentView.convert(close.bounds, from: close)
        let zoomFrame = contentView.convert(zoom.bounds, from: zoom)
        let minimizeFrame = contentView.convert(minimize.bounds, from: minimize)
        // AppKit's content view counts from the bottom; SwiftUI from the top.
        let midY = contentView.isFlipped ? closeFrame.midY : contentView.bounds.height - closeFrame.midY
        let frame = TrafficLightsFrame(
            midY: midY,
            maxX: zoomFrame.maxX,
            spacing: max(0, minimizeFrame.minX - closeFrame.maxX)
        )
        guard frame != self.lastReported else { return }
        self.lastReported = frame
        // Not during SwiftUI's update of the view that reads it.
        Task { @MainActor [weak self] in
            self?.onChange?(frame)
        }
    }
}
