import SwiftUI

// MARK: - Chip

/// One choice in a row of them: a channel tab's sort or filter, a category of Explore. The whole
/// capsule takes the tap, and a little around it.
struct Chip: View {
    /// How far above and below the capsule a tap still counts.
    static let reach: CGFloat = 7

    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            ChipLabel(title: self.title, isSelected: self.isSelected, opensMenu: false)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(self.isSelected ? .isSelected : [])
    }
}

// MARK: - ChipLabel

struct ChipLabel: View {
    let title: String
    let isSelected: Bool
    let opensMenu: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(self.title)
            if self.opensMenu {
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .fontWeight(.semibold)
                    .accessibilityHidden(true)
            }
        }
        .font(.footnote.weight(self.isSelected ? .semibold : .regular))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .foregroundStyle(self.isSelected ? Color(.systemBackground) : .primary)
        .background(self.isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), in: .capsule)
        .animation(.snappy(duration: 0.2), value: self.isSelected)
        .padding(.vertical, Chip.reach)
        .contentShape(.rect)
    }
}
