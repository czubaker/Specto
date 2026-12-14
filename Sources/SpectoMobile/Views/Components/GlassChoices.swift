import SwiftUI

// MARK: - GlassChoiceRow

/// A row of glass buttons (`ChoiceChip`, the Mac's too) to pick one thing from: Home's
/// categories, the kinds of result a music search is narrowed to. It scrolls sideways when the
/// buttons do not fit.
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
