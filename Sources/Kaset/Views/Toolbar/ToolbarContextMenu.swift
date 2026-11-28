import AppKit
import SwiftUI

// MARK: - ToolbarContextMenu

/// Right-clicking the main window's toolbar offers Customize Toolbar…, as in
/// Finder, opening Kaset's own customization sheet, along with the toolbar's
/// own Icon and Text / Icon Only, whose menu this replaces (AppKit offers
/// Customize Toolbar… only for its own customization, which is off).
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

    /// Whether the view clicked, or one it sits in below the toolbar itself,
    /// brings its own context menu, which should win. The toolbar's own menu
    /// is the one this replaces.
    private static func hasOwnMenu(at event: NSEvent, in window: NSWindow) -> Bool {
        guard let frameView = window.contentView?.superview else { return false }
        var view = frameView.hitTest(frameView.convert(event.locationInWindow, from: nil))
        while let current = view, current !== frameView {
            if NSStringFromClass(type(of: current)).hasPrefix("NSToolbar") {
                return false
            }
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
        menu.addItem(self.item(String(localized: "Customize Toolbar…"), action: #selector(self.customizeToolbar)))
        if let toolbar = self.window?.toolbar {
            menu.addItem(.separator())
            let iconAndText = self.item(String(localized: "Icon and Text"), action: #selector(self.showIconAndText))
            iconAndText.state = toolbar.displayMode == .iconAndLabel ? .on : .off
            menu.addItem(iconAndText)
            let iconOnly = self.item(String(localized: "Icon Only"), action: #selector(self.showIconOnly))
            iconOnly.state = toolbar.displayMode == .iconOnly || toolbar.displayMode == .default ? .on : .off
            menu.addItem(iconOnly)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: contentView)
    }

    private func item(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func customizeToolbar() {
        self.customize?()
    }

    @objc private func showIconAndText() {
        self.window?.toolbar?.displayMode = .iconAndLabel
    }

    @objc private func showIconOnly() {
        self.window?.toolbar?.displayMode = .iconOnly
    }
}
