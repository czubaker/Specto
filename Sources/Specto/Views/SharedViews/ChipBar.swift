import SwiftUI

// MARK: - ChipBar

/// A row of chips that picks one of `options`: the glass chips of Home's categories
/// (`GlassChipStyle`), the selected one under a grey wash, in place of a segmented control.
/// The row scrolls sideways when the chips don't fit, and keeps the selected chip in view.
///
/// Each chip is a button carrying the selected trait, inside a container
/// named `title`, so VoiceOver reads the row like a set of tabs. With
/// keyboard navigation on, Tab reaches the chips and the arrow keys move the
/// selection along the row. Tapping the selected chip does nothing, as with
/// a segmented control. To animate what the selection changes, pass a binding
/// with `.animation(_:)`.
struct ChipBar<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let options: [Value]
    private let leadingLabel: String?
    private let chipIdentifier: ((Value) -> String)?
    private let label: (Value) -> String

    @FocusState private var focusedOption: Value?
    @Environment(\.layoutDirection) private var layoutDirection

    /// - Parameters:
    ///   - title: What the row picks, for VoiceOver (the old picker's label).
    ///   - leadingLabel: Optional text shown before the chips.
    ///   - chipIdentifier: Optional accessibility identifier for each chip.
    ///   - label: Each option's chip text, already localized.
    init(
        _ title: String,
        selection: Binding<Value>,
        options: [Value],
        leadingLabel: String? = nil,
        chipIdentifier: ((Value) -> String)? = nil,
        label: @escaping (Value) -> String
    ) {
        self.title = title
        self._selection = selection
        self.options = options
        self.leadingLabel = leadingLabel
        self.chipIdentifier = chipIdentifier
        self.label = label
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if let leadingLabel = self.leadingLabel {
                        Text(leadingLabel)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    ForEach(self.options, id: \.self) { option in
                        self.chip(option)
                    }
                }
                // Room for the glass's own shadow and the keyboard focus ring, which the
                // scroll view would cut.
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear {
                proxy.scrollTo(self.selection)
            }
            .onChange(of: self.selection) { _, selection in
                withAnimation(AppAnimation.standard) {
                    proxy.scrollTo(selection)
                }
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            self.moveSelection(press.key)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(self.title)
    }

    private func chip(_ option: Value) -> some View {
        let isSelected = option == self.selection
        return Button(self.label(option)) {
            self.select(option)
        }
        .buttonStyle(.glassChip(isPicked: isSelected))
        .focused(self.$focusedOption, equals: option)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(ChipIdentifier(identifier: self.chipIdentifier?(option)))
        .id(option)
    }

    private func select(_ option: Value) {
        guard option != self.selection else { return }
        self.selection = option
    }

    /// Left and right arrows on a focused chip pick its neighbour, in
    /// reading order flipped for right-to-left layouts.
    private func moveSelection(_ key: KeyEquivalent) -> KeyPress.Result {
        guard let focused = self.focusedOption,
              let index = self.options.firstIndex(of: focused)
        else { return .ignored }
        let forward = (key == .rightArrow) == (self.layoutDirection == .leftToRight)
        let next = index + (forward ? 1 : -1)
        guard self.options.indices.contains(next) else { return .handled }
        let option = self.options[next]
        self.select(option)
        self.focusedOption = option
        return .handled
    }
}

// MARK: - ChipIdentifier

/// Sets an accessibility identifier when there is one.
private struct ChipIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier = self.identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

// MARK: - ChipMenuLabel

/// The label of a pull-down menu drawn as a chip (see
/// ``SwiftUI/View/chipMenuStyle(isActive:)``): an optional symbol, the
/// title, and a small chevron.
struct ChipMenuLabel: View {
    let title: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage = self.systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text(self.title)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// Draws a pull-down `Menu` as a chip, for a choice that reads better as
    /// a menu than as a row of chips (a sort order, extra filters), next to a
    /// ``ChipBar``. `isActive` gives it the selected chip's fill, for a menu
    /// whose choices are in effect.
    func chipMenuStyle(isActive: Bool = false) -> some View {
        self
            .menuStyle(.button)
            .buttonStyle(.glassChip(isPicked: isActive))
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

// MARK: - Preview

#Preview {
    @Previewable @State var selection = "Videos"
    VStack(alignment: .leading, spacing: 16) {
        ChipBar("Channel Section", selection: $selection, options: ["Home", "Videos", "Shorts", "Live", "Playlists"]) { $0 }
        Menu {
            Button("Latest") {}
            Button("Popular") {}
        } label: {
            ChipMenuLabel(title: "Latest", systemImage: "arrow.up.arrow.down")
        }
        .chipMenuStyle()
    }
    .padding()
    .frame(width: 520)
}
