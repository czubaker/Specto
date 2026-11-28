import AppKit
import SwiftUI

// MARK: - ToolbarItemFlexibleWidth

/// Lets the window toolbar narrow the item this sits in, down to its
/// content's minimum width, when the content's ideal width doesn't fit.
///
/// SwiftUI gives a toolbar item its content's ideal width, and AppKit moves
/// an item it can't fit into the overflow menu instead of narrowing it,
/// unless the item has a minimum and maximum size. Those two properties are
/// deprecated in favor of constraints, yet they're still what makes AppKit
/// narrow an item. An overflowed item's content isn't drawn, so this view
/// couldn't set them then: the content starts at its minimum width, which
/// always fits, and widens to its ideal width once `onSized` has run.
struct ToolbarItemFlexibleWidth: NSViewRepresentable {
    /// The content's widths, without any padding the item adds around it.
    let minWidth: CGFloat
    /// The width the content asks for right now.
    let idealWidth: CGFloat
    let maxWidth: CGFloat
    /// Called once the item has its sizes, so the content can widen.
    let onSized: @MainActor () -> Void

    func makeNSView(context _: Context) -> ToolbarItemFlexibleWidthView {
        ToolbarItemFlexibleWidthView(frame: .zero)
    }

    func updateNSView(_ view: ToolbarItemFlexibleWidthView, context _: Context) {
        view.minWidth = self.minWidth
        view.idealWidth = self.idealWidth
        view.maxWidth = self.maxWidth
        view.onSized = self.onSized
        view.scheduleUpdate()
    }
}

// MARK: - ToolbarItemFlexibleWidthView

@MainActor
final class ToolbarItemFlexibleWidthView: NSView {
    var minWidth: CGFloat = 0
    var idealWidth: CGFloat = 0
    var maxWidth: CGFloat = 0
    var onSized: (@MainActor () -> Void)?

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.scheduleUpdate()
    }

    /// After the current update, when the item view's ideal width is the new
    /// content's.
    func scheduleUpdate() {
        Task { @MainActor [weak self] in
            self?.updateItemSize()
        }
    }

    private func updateItemSize() {
        guard let item = self.window?.toolbar?.items.first(where: { item in
            item.view.map { self.isDescendant(of: $0) } ?? false
        }), let view = item.view else { return }
        // The item's padding around the content, as its ideal width shows.
        let padding = view.intrinsicContentSize.width - self.idealWidth
        guard padding >= 0 else { return }
        let height = max(view.fittingSize.height, 1)
        item.setSize(NSSize(width: self.minWidth + padding, height: height), forKey: "minSize")
        item.setSize(NSSize(width: self.maxWidth + padding, height: height), forKey: "maxSize")
        self.onSized?()
    }
}

private extension NSToolbarItem {
    /// Sets `minSize` or `maxSize` through key-value coding, which keeps the
    /// deprecation warnings of the properties themselves out of the build.
    func setSize(_ size: NSSize, forKey key: String) {
        guard (self.value(forKey: key) as? NSValue)?.sizeValue != size else { return }
        self.setValue(NSValue(size: size), forKey: key)
    }
}
