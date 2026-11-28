import AppKit
import SwiftUI

// MARK: - ToolbarContextMenu

/// Right-clicking the main window's toolbar offers Customize Toolbar…, as in
/// Finder, opening Kaset's own customization sheet. SwiftUI's toolbar has no
/// context menu of its own once AppKit's customization is off.
struct ToolbarContextMenu: NSViewRepresentable {
    let customize: @MainActor () -> Void

    func makeNSView(context _: Context) -> ToolbarContextMenuView {
        let view = ToolbarContextMenuView(frame: .zero)
        view.customize = self.customize
        return view
    }

    func updateNSView(_ view: ToolbarContextMenuView, context _: Context) {
        view.customize = self.customize
    }

    static func dismantleNSView(_ view: ToolbarContextMenuView, coordinator _: Void) {
        view.stopMonitoring()
    }
}

// MARK: - ToolbarContextMenuView

@MainActor
final class ToolbarContextMenuView: NSView {
    var customize: (@MainActor () -> Void)?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.stopMonitoring()
        guard self.window != nil else { return }
        self.monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, self.handles(event) else { return event }
            self.showMenu(for: event)
            return nil
        }
    }

    func stopMonitoring() {
        if let monitor = self.monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    /// A right-click (or Control-click) in this window's title bar while its
    /// toolbar shows, on nothing that has a menu of its own.
    private func handles(_ event: NSEvent) -> Bool {
        let isContextClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard isContextClick, let window = self.window, event.window === window,
              window.toolbar?.isVisible == true,
              Self.isInTitleBar(event.locationInWindow, of: window)
        else { return false }
        return !Self.hasOwnMenu(at: event, in: window)
    }

    /// Whether the view clicked, or one it sits in, brings its own context
    /// menu, which should win.
    private static func hasOwnMenu(at event: NSEvent, in window: NSWindow) -> Bool {
        guard let frameView = window.contentView?.superview else { return false }
        var view = frameView.hitTest(frameView.convert(event.locationInWindow, from: nil))
        while let current = view, current !== frameView {
            if current.menu(for: event) != nil {
                return true
            }
            view = current.superview
        }
        return false
    }

    static func isInTitleBar(_ point: NSPoint, of window: NSWindow) -> Bool {
        point.y > window.contentLayoutRect.maxY && point.y <= window.frame.height
    }

    private func showMenu(for event: NSEvent) {
        guard let contentView = self.window?.contentView else { return }
        let menu = NSMenu()
        let item = NSMenuItem(
            title: String(localized: "Customize Toolbar…"),
            action: #selector(self.customizeToolbar),
            keyEquivalent: ""
        )
        item.target = self
        menu.addItem(item)
        NSMenu.popUpContextMenu(menu, with: event, for: contentView)
    }

    @objc private func customizeToolbar() {
        self.customize?()
    }
}
