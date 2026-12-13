import SwiftUI

// MARK: - GlassChoiceRow

/// A row of glass buttons to pick one thing from: Home's categories, the kinds of result a
/// music search is narrowed to. It scrolls sideways when the buttons do not fit.
struct GlassChoiceRow<Content: View>: View {
    /// What the row is, for VoiceOver.
    let label: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    self.content()
                }
                .padding(.horizontal, 16)
                // Room for the glass's own shadow, which the scroll view would cut.
                .padding(.vertical, 6)
            }
        }
        .scrollIndicators(.hidden)
        .padding(.vertical, -6)
        .accessibilityLabel(self.label)
    }
}

// MARK: - GlassChoiceButton

/// One choice of a `GlassChoiceRow`. The picked one takes the accent.
struct GlassChoiceButton: View {
    let title: String
    let isPicked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            Text(self.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(self.isPicked ? Color.white : Color.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(minHeight: 38)
                .glassEffect(
                    self.isPicked ? .regular.tint(PackageResourceLookup.brandAccent).interactive() : .regular.interactive(),
                    in: .capsule
                )
                .contentShape(.capsule)
                .animation(.snappy(duration: 0.25), value: self.isPicked)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(self.isPicked ? .isSelected : [])
    }
}
