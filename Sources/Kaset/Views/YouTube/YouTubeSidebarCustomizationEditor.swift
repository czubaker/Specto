import SwiftUI

// MARK: - YouTubeSidebarCustomizationEditor

/// The Sidebar tab of YouTube's customization sheet: each section's items in
/// the order the sidebar shows them, to drag into another order.
struct YouTubeSidebarCustomizationEditor: View {
    @Bindable private var settings = SettingsManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 24) {
                ForEach(YouTubeSidebarSection.allCases, id: \.self) { section in
                    let items = self.settings.youtubeSidebarOrder.items(in: section)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title)
                            .font(.headline)
                        List {
                            ForEach(items) { item in
                                Label(item.displayName, systemImage: item.icon)
                                    .padding(.vertical, 2)
                            }
                            .onMove { source, destination in
                                withAnimation(AppAnimation.quick) {
                                    self.settings.youtubeSidebarOrder.move(fromOffsets: source, toOffset: destination, in: section)
                                }
                            }
                        }
                        // A rounded well, like the sheet's other item areas,
                        // not a bordered box.
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .scrollDisabled(true)
                        .frame(height: CGFloat(items.count) * 28 + 8)
                        .background(Color.secondary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Label(
                String(localized: "In the sidebar itself, hold ⌘ and drag an item to move it."),
                systemImage: "command"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
