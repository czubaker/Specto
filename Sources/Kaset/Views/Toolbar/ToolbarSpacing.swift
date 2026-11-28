import CoreGraphics

// MARK: - ToolbarSpacing

/// The room around the toolbar's items that AppKit doesn't leave itself.
///
/// AppKit runs glass buttons together into one capsule and leaves 16pt
/// between the sidebar's section and the first button, but only 4pt between
/// a button and an item without a background (thumbnail, details, avatar),
/// and none between two such items. Those items take the difference as
/// padding, so the gaps match: 16pt beside a button, 10pt between two of
/// them, as on the player bar.
///
/// Separator splits a capsule where AppKit has one to split, with its own
/// fixed space (8pt) between buttons in the middle and at the trailing end.
/// Beside an item without a background it adds 8pt of padding to that item
/// instead, so separators work as small spaces and stack. At the leading
/// end AppKit ignores the fixed space, so a separator between two buttons
/// there is a clear item of no width. A separator with nothing on one side
/// (its neighbors there are hidden right now, or it's at the end of its
/// stretch) has nothing to separate and draws nothing.
enum ToolbarSpacing {
    enum Kind: Equatable {
        /// A button or menu on glass.
        case glass
        /// A thumbnail, an avatar, or details, without a background.
        case plain
        /// Space: a clear item of its own.
        case space
        case separator
    }

    enum Slot: Equatable {
        /// An item, with padding on its sides; only plain items get any.
        case item(leading: CGFloat, trailing: CGFloat)
        /// A separator drawn as the toolbar's fixed space.
        case spacer
        /// A separator drawn as a clear item of no width.
        case gap
        /// A separator taken into a neighbor's padding, drawing nothing.
        case absorbed
    }

    /// Beside a button, on top of the 4pt AppKit leaves.
    static let besideGlass: CGFloat = 12
    /// Each side of two plain items next to each other.
    static let besidePlain: CGFloat = 5
    /// After the sidebar's section, on top of the 12pt AppKit leaves.
    static let atLeadingEdge: CGFloat = 4
    /// What each separator adds beside a plain item.
    static let separator: CGFloat = 8

    /// The slots for one stretch of the toolbar between Flexible Spaces.
    /// - Parameters:
    ///   - atLeadingEnd: whether it's the stretch at the leading end.
    ///   - hasLiquidGlass: whether the toolbar is macOS 26's, which these
    ///     gaps are measured against. Before it, items keep AppKit's own
    ///     spacing and separators draw nothing.
    static func slots(_ kinds: [Kind], atLeadingEnd: Bool, hasLiquidGlass: Bool = true) -> [Slot] {
        guard hasLiquidGlass else {
            return kinds.map { $0 == .separator ? .spacer : .item(leading: 0, trailing: 0) }
        }
        var leading = [CGFloat](repeating: 0, count: kinds.count)
        var trailing = [CGFloat](repeating: 0, count: kinds.count)
        var separators = [Slot](repeating: .absorbed, count: kinds.count)

        let items = kinds.indices.filter { kinds[$0] != .separator }
        for (position, index) in items.enumerated() where kinds[index] == .plain {
            let previous = position > 0 ? kinds[items[position - 1]] : nil
            let next = position + 1 < items.count ? kinds[items[position + 1]] : nil
            leading[index] = Self.padding(beside: previous, atLeadingEdge: atLeadingEnd)
            trailing[index] = Self.padding(beside: next, atLeadingEdge: false)
        }

        var start = 0
        while start < kinds.count {
            guard kinds[start] == .separator else {
                start += 1
                continue
            }
            var end = start
            while end < kinds.count, kinds[end] == .separator {
                end += 1
            }
            guard start > 0, end < kinds.count else {
                start = end
                continue
            }
            let room = CGFloat(end - start) * Self.separator
            if kinds[end] == .plain {
                leading[end] += room
            } else if kinds[start - 1] == .plain {
                trailing[start - 1] += room
            } else {
                for index in start ..< end {
                    separators[index] = atLeadingEnd ? .gap : .spacer
                }
            }
            start = end
        }

        return kinds.indices.map { index in
            kinds[index] == .separator
                ? separators[index]
                : .item(leading: leading[index], trailing: trailing[index])
        }
    }

    private static func padding(beside neighbor: Kind?, atLeadingEdge: Bool) -> CGFloat {
        switch neighbor {
        case .glass: self.besideGlass
        case .plain: self.besidePlain
        case nil: atLeadingEdge ? Self.atLeadingEdge : 0
        case .space, .separator: 0
        }
    }
}
