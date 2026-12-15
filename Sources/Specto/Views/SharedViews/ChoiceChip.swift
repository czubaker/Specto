import SwiftUI

// MARK: - ChoiceChip

/// One choice of a row to pick one thing from, on the Mac, the iPad and the iPhone: Home's
/// categories, the kinds of result a music search is narrowed to.
///
/// A glass capsule. The picked one is the same glass under a grey wash with its title at full
/// strength, a step stronger than the tab bar's selected pill and never the accent: a filter
/// under the tabs shouldn't be louder than the tab it filters (ADR-0081).
struct ChoiceChip: View {
    let title: String
    let isPicked: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    /// A finger's height on iPhone and iPad; a pointer's on the Mac, as the toolbar's tabs.
    static var height: CGFloat {
        #if os(macOS)
            30
        #else
            38
        #endif
    }

    static var horizontalPadding: CGFloat {
        #if os(macOS)
            14
        #else
            16
        #endif
    }

    /// The wash over the picked chip's glass: drawn on the glass, not as its tint, which an
    /// inactive window and the pointer's highlight both faded until the pick didn't read
    /// (seen on the Mac, 2026-12-14).
    static func pickedWash(_ colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.26 : 0.14)
    }

    var body: some View {
        Button(self.title, action: self.action)
            .buttonStyle(.glassChip(isPicked: self.isPicked))
            .accessibilityAddTraits(self.isPicked ? .isSelected : [])
    }
}

// MARK: - GlassChipStyle

/// The chip's look as a button style: `ChoiceChip`, the chips of a `ChipBar`, and the menus
/// drawn as chips beside them (`chipMenuStyle`), so every chip row on the Mac and the iPad is
/// the same glass capsule.
struct GlassChipStyle: ButtonStyle {
    var isPicked: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(self.isPicked ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.82)))
            .padding(.horizontal, ChoiceChip.horizontalPadding)
            .frame(minHeight: ChoiceChip.height)
            .background {
                if self.isPicked {
                    Capsule().fill(ChoiceChip.pickedWash(self.colorScheme))
                }
            }
            .compatGlass(interactive: true, in: .capsule)
            .contentShape(.capsule)
            .opacity(self.isEnabled ? 1 : 0.5)
            .animation(.snappy(duration: 0.25), value: self.isPicked)
    }
}

extension ButtonStyle where Self == GlassChipStyle {
    /// The glass chip; `isPicked` gives it the picked chip's wash.
    static func glassChip(isPicked: Bool) -> GlassChipStyle {
        GlassChipStyle(isPicked: isPicked)
    }
}
