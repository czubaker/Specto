import SwiftUI

// MARK: - TabBarCustomizationEditor

/// The Tabs page of the customization sheet: the source's tabs as the
/// toolbar shows them, above every tab in order, to turn on or off (one
/// always stays) and drag into another order.
struct TabBarCustomizationEditor<Tab: TabBarTab>: View {
    @Binding var layout: TabBarLayout<Tab>

    #if os(iOS)
        /// The list's height as its rows make it: iOS draws a row taller than asked (49 points
        /// for 44 on iOS 26), so a height counted from the rows cut off the last ones.
        @State private var listHeight: CGFloat?
    #endif

    /// A plain list's row, separator included.
    private static var rowHeight: CGFloat {
        #if os(macOS)
            32
        #else
            // A row a finger can take, with the reorder handle beside the switch.
            44
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // The toolbar's middle in miniature, first tab selected.
            ToolbarTabBar(
                tabs: self.layout.visibleTabs,
                selection: self.layout.visibleTabs.first,
                maxWidth: .infinity,
                accessibilityIdentifier: { "tabsPreview.\($0.id)" },
                select: { _ in },
                isPreview: true
            )
            .allowsHitTesting(false)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 22, style: .continuous))
            .accessibilityHidden(true)

            List {
                ForEach(self.layout.order, id: \.self) { tab in
                    self.row(for: tab)
                }
                .onMove { source, destination in
                    withAnimation(AppAnimation.quick) {
                        self.layout.move(fromOffsets: source, toOffset: destination)
                    }
                }
            }
            #if os(iOS)
            // A touch list moves its rows by the handles edit mode shows.
            .environment(\.editMode, .constant(.active))
            #endif
            // A rounded well, like the sheet's other item areas, not a
            // bordered box.
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            #if os(macOS)
                .frame(height: CGFloat(self.layout.order.count) * Self.rowHeight + 16)
            #else
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                } action: { _, height in
                    // Nothing before the list's first layout: a list made 0 high never lays out.
                    guard height > 0 else { return }
                    self.listHeight = height
                }
                .frame(height: self.listHeight ?? CGFloat(self.layout.order.count) * Self.rowHeight + 16)
            #endif
                .background(Color.secondary.opacity(0.06), in: .rounded(CornerRadius.medium))
                .clipShape(.rounded(CornerRadius.medium))
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
        }
        .animation(AppAnimation.quick, value: self.layout)
    }

    private func row(for tab: Tab) -> some View {
        let isVisible = self.layout.isVisible(tab)
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { isVisible },
                set: { self.layout.setVisible($0, for: tab) }
            )) {
                Label(tab.displayName, systemImage: tab.icon)
                    .foregroundStyle(isVisible ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
            #if os(macOS)
            .toggleStyle(.checkbox)
            #else
            .toggleStyle(.switch)
            #endif
            // The last tab stays.
            .disabled(isVisible && !self.layout.canHide(tab))
            #if os(macOS)
                Spacer()
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            #endif
        }
        .frame(height: Self.rowHeight - 8)
        #if os(iOS)
            // iOS 26's own insets made a row 65 points (seen on the iPad, 2026-12-13).
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            // On the well, not on rows of their own.
            .listRowBackground(Color.clear)
        #endif
    }
}
