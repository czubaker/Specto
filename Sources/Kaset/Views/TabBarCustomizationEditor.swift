import SwiftUI

// MARK: - TabBarCustomizationEditor

/// The Tabs page of the customization sheet: the source's tabs as the
/// toolbar shows them, above every tab in order, to turn on or off (one
/// always stays) and drag into another order.
struct TabBarCustomizationEditor<Tab: TabBarTab>: View {
    @Binding var layout: TabBarLayout<Tab>

    /// A plain list's row, separator included.
    private static var rowHeight: CGFloat {
        32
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
            // A rounded well, like the sheet's other item areas, not a
            // bordered box.
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: CGFloat(self.layout.order.count) * Self.rowHeight + 16)
            .background(Color.secondary.opacity(0.06), in: .rect(cornerRadius: 14, style: .continuous))
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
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
            .toggleStyle(.checkbox)
            // The last tab stays.
            .disabled(isVisible && !self.layout.canHide(tab))
            Spacer()
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(height: Self.rowHeight - 8)
    }
}
