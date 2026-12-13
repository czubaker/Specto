#if os(macOS)
    import AppKit
#else
    // The iPad's Customize sheet draws the Tabs page's preview with this bar.
    import UIKit
#endif
import SwiftUI

// MARK: - ToolbarTabBar

/// The section tabs in the middle of the toolbar: text labels in one glass
/// capsule, the selected one on a soft grey pill, thin separators between
/// the others. Tabs that don't fit go into a More menu at the end, last tab
/// first.
///
/// Clicking the selected tab again goes back to its first page, as a
/// sidebar row did.
struct ToolbarTabBar<Tab: ToolbarTab>: View {
    let tabs: [Tab]
    /// The section on screen; nil, or a tab not in `tabs`, highlights none.
    let selection: Tab?
    /// The width the capsule may take, from ``ToolbarTabBarLayout``.
    let maxWidth: CGFloat
    let accessibilityIdentifier: (Tab) -> String
    let select: (Tab) -> Void
    /// For the customization sheet's preview, which sits on the sheet rather
    /// than in the toolbar, so it draws a capsule of its own.
    var isPreview = false

    @State private var hoveredTab: Tab?
    @Namespace private var pillNamespace

    var body: some View {
        let count = ToolbarTabBarLayout.visibleCount(
            titles: self.tabs.map(\.displayName),
            moreTitle: String(localized: "More"),
            maxWidth: self.maxWidth
        )
        let visible = Array(self.tabs.prefix(count))
        let overflow = Array(self.tabs.dropFirst(count))

        HStack(spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.element) { index, tab in
                self.tabButton(tab, separatorBefore: index > 0 && self.showsSeparator(between: visible[index - 1], and: tab))
            }
            if !overflow.isEmpty {
                self.moreMenu(overflow, separatorBefore: visible.last.map { self.showsSeparator(between: $0, and: nil) } ?? false)
            }
        }
        .padding(ToolbarTabBarLayout.inset)
        .fixedSize()
        .background {
            if self.isPreview {
                Capsule()
                    .fill(.background)
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            }
        }
        .toolbarItemBackground(isEnabled: !self.isPreview)
        .animation(AppAnimation.quick, value: self.selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Tabs"))
    }

    private func isSelected(_ tab: Tab) -> Bool {
        self.selection == tab
    }

    /// A separator sits between two labels that are neither selected nor
    /// under the pointer, so it never cuts into a pill. `nil` is the More
    /// menu.
    private func showsSeparator(between first: Tab, and second: Tab?) -> Bool {
        let neighbors = [first] + (second.map { [$0] } ?? [])
        return !neighbors.contains { self.isSelected($0) || self.hoveredTab == $0 }
    }

    private func tabButton(_ tab: Tab, separatorBefore: Bool) -> some View {
        let isSelected = self.isSelected(tab)
        return Button {
            self.select(tab)
        } label: {
            ToolbarTabLabel(
                title: tab.displayName,
                isSelected: isSelected,
                isHovered: self.hoveredTab == tab,
                pillNamespace: self.pillNamespace
            )
        }
        .buttonStyle(.plain)
        .overlay(alignment: .leading) {
            ToolbarTabSeparator(isVisible: separatorBefore)
        }
        .onHover { hovering in
            if hovering {
                self.hoveredTab = tab
            } else if self.hoveredTab == tab {
                self.hoveredTab = nil
            }
        }
        .help(tab.displayName)
        .accessibilityIdentifier(self.accessibilityIdentifier(tab))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The tabs that don't fit, with the selected one checked; the label
    /// takes the pill while one of them is on screen.
    private func moreMenu(_ overflow: [Tab], separatorBefore: Bool) -> some View {
        let selectsOverflow = overflow.contains { self.isSelected($0) }
        return Menu {
            ForEach(overflow, id: \.self) { tab in
                Toggle(isOn: Binding(
                    get: { self.isSelected(tab) },
                    set: { _ in self.select(tab) }
                )) {
                    Label(tab.displayName, systemImage: tab.icon)
                }
                .accessibilityIdentifier(self.accessibilityIdentifier(tab))
            }
        } label: {
            ToolbarTabLabel(
                title: String(localized: "More"),
                showsChevron: true,
                isSelected: selectsOverflow,
                isHovered: false,
                pillNamespace: self.pillNamespace
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .overlay(alignment: .leading) {
            ToolbarTabSeparator(isVisible: separatorBefore && !selectsOverflow)
        }
        .help(String(localized: "More"))
        .accessibilityIdentifier(AccessibilityID.TabBar.moreMenu)
    }
}

// MARK: - ToolbarTabLabel

/// One tab's label: its title, on the grey pill when it's selected and a
/// fainter one under the pointer.
private struct ToolbarTabLabel: View {
    let title: String
    var showsChevron = false
    let isSelected: Bool
    let isHovered: Bool
    let pillNamespace: Namespace.ID

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: ToolbarTabBarLayout.chevronSpacing) {
            Text(self.title)
                .font(Font(ToolbarTabBarLayout.font))
                .lineLimit(1)
                .fixedSize()
            if self.showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: ToolbarTabBarLayout.chevronSize, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(self.isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.82)))
        .padding(.horizontal, ToolbarTabBarLayout.horizontalPadding)
        .frame(height: ToolbarTabBarLayout.pillHeight)
        .background {
            if self.isSelected {
                Capsule()
                    .fill(Color.primary.opacity(self.colorScheme == .dark ? 0.16 : 0.08))
                    .matchedGeometryEffect(id: "selectedTab", in: self.pillNamespace)
            } else if self.isHovered {
                Capsule()
                    .fill(Color.primary.opacity(self.colorScheme == .dark ? 0.08 : 0.045))
            }
        }
        .contentShape(Capsule())
    }
}

// MARK: - ToolbarTabSeparator

private struct ToolbarTabSeparator: View {
    let isVisible: Bool

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(0.14))
            .frame(width: 1, height: 14)
            .offset(x: -0.5)
            .opacity(self.isVisible ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - ToolbarTabBarLayout

/// The tab bar's measurements, and how many tabs fit in the toolbar.
enum ToolbarTabBarLayout {
    #if os(macOS)
        static var font: NSFont {
            NSFont.systemFont(ofSize: 13, weight: .medium)
        }
    #else
        /// Larger than the Mac's, for the iPad's taller capsule.
        static var font: UIFont {
            UIFont.systemFont(ofSize: 15, weight: .medium)
        }
    #endif

    static let horizontalPadding: CGFloat = 12
    #if os(macOS)
        /// The pill's height; the capsule adds `inset` around it, which keeps the
        /// two concentric and the capsule as tall as a toolbar button.
        static let pillHeight: CGFloat = 28
    #else
        /// With the inset, as tall as the iPad's round bar buttons (44 points), as the Mac's
        /// capsule is as tall as its toolbar buttons.
        static let pillHeight: CGFloat = 36
    #endif
    static let inset: CGFloat = 4
    static let chevronSize: CGFloat = 9
    static let chevronSpacing: CGFloat = 4

    /// How far the toolbar's leading items reach into the window: the window
    /// buttons, then Back and Forward in one capsule. Measured on macOS 26,
    /// whose buttons are the largest.
    static let leadingExtent: CGFloat = 96 + 73

    /// How far the trailing items reach: the account menu, Search, the
    /// notifications button and the button to the other source when they
    /// show, and room for a button the page on screen adds (the watch page's
    /// Ask).
    static func trailingExtent(showsSourceButton: Bool, showsNotifications: Bool) -> CGFloat {
        let accountAndSearch: CGFloat = 8 + 30 + 7 + 36
        let button: CGFloat = 8 + 36
        return accountAndSearch
            + (showsNotifications ? button : 0)
            + (showsSourceButton ? button : 0)
            + button
    }

    /// The width the capsule may take: the toolbar centers it in the window,
    /// so it must clear the wider of the two ends on both sides.
    static func maxWidth(windowWidth: CGFloat, leadingExtent: CGFloat, trailingExtent: CGFloat) -> CGFloat {
        let gap: CGFloat = 12
        return max(0, windowWidth - 2 * max(leadingExtent, trailingExtent) - 2 * gap)
    }

    /// A tab's width in the capsule.
    static func tabWidth(_ title: String, showsChevron: Bool = false) -> CGFloat {
        let text = (title as NSString).size(withAttributes: [.font: self.font]).width.rounded(.up)
        let chevron = showsChevron ? self.chevronSpacing + self.chevronSize + 2 : 0
        return text + chevron + 2 * self.horizontalPadding
    }

    /// How many tabs, from the first, fit in `maxWidth`, leaving room for
    /// More when some don't. Every tab when they all fit.
    static func visibleCount(titles: [String], moreTitle: String, maxWidth: CGFloat) -> Int {
        self.visibleCount(
            tabWidths: titles.map { self.tabWidth($0) },
            moreWidth: self.tabWidth(moreTitle, showsChevron: true),
            maxWidth: maxWidth
        )
    }

    static func visibleCount(tabWidths: [CGFloat], moreWidth: CGFloat, maxWidth: CGFloat) -> Int {
        let insets = 2 * self.inset
        if insets + tabWidths.reduce(0, +) <= maxWidth {
            return tabWidths.count
        }
        var used = insets + moreWidth
        var count = 0
        for width in tabWidths {
            guard used + width <= maxWidth else { break }
            used += width
            count += 1
        }
        return count
    }
}

// MARK: - Toolbar Item Background

extension View {
    /// The glass capsule behind a control in the toolbar. On macOS 26 the
    /// toolbar draws it, as for its buttons, so the control adds none (two
    /// layers of glass would stack); before that the toolbar draws nothing,
    /// so the control draws the material capsule.
    @ViewBuilder
    func toolbarItemBackground(isEnabled: Bool = true) -> some View {
        #if os(macOS)
            if #available(macOS 26.0, *) {
                self
            } else {
                self.compatGlass(in: Capsule(), isEnabled: isEnabled)
            }
        #else
            // The iPad's toolbar draws no glass behind an item in its middle: the control draws
            // the glass of the round buttons beside it.
            if isEnabled {
                self.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                self
            }
        #endif
    }
}

// MARK: - AccessibilityID.TabBar

extension AccessibilityID {
    enum TabBar {
        static let moreMenu = "tabBar.more"
    }
}
