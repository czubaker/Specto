import SwiftUI

// MARK: - PlayerBarIconButton

struct PlayerBarIconButton<Icon: View>: View {
    let action: () -> Void
    var isSelected = false
    var accessibilityID: String?
    var accessibilityLabel: String?
    var accessibilityValue: String?
    @ViewBuilder var icon: () -> Icon

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: self.action) {
            Label {
                Text(self.accessibilityLabel ?? "")
            } icon: {
                self.icon()
                    .frame(width: PlayerBarIconButtonMetrics.size, height: PlayerBarIconButtonMetrics.size)
                    .background {
                        RoundedRectangle(cornerRadius: PlayerBarIconButtonMetrics.cornerRadius, style: .continuous)
                            .fill(self.backgroundColor)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: PlayerBarIconButtonMetrics.cornerRadius, style: .continuous))
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(PlayerBarIconButtonStyle())
        .frame(width: PlayerBarIconButtonMetrics.size, height: PlayerBarIconButtonMetrics.size)
        .contentShape(RoundedRectangle(cornerRadius: PlayerBarIconButtonMetrics.cornerRadius, style: .continuous))
        .playerBarAccessibilityIdentifier(self.accessibilityID)
        .playerBarAccessibilityLabel(self.accessibilityLabel)
        .playerBarAccessibilityValue(self.accessibilityValue)
        .opacity(self.isEnabled ? 1 : 0.38)
        .onHover { hovering in
            withAnimation(AppAnimation.quick) {
                self.isHovering = hovering
            }
        }
    }

    private var backgroundColor: Color {
        let baseColor: Color = self.colorScheme == .dark ? .white : .black
        if self.isHovering, self.isEnabled {
            return baseColor.opacity(PlayerBarIconButtonMetrics.hoverOpacity)
        }
        if self.isSelected {
            return baseColor.opacity(PlayerBarIconButtonMetrics.selectedOpacity)
        }
        return .clear
    }
}

// MARK: - PlayerBarShareButton

/// Shares a link from the player bar, the song's or the video's: the Mac's share picker, with
/// Copy Link first, or the iPad's share sheet. Dimmed with nothing to share.
struct PlayerBarShareButton: View {
    let url: URL?

    var body: some View {
        #if os(macOS)
            PlayerBarIconButton(
                action: {
                    guard let url = self.url else { return }
                    ShareContextMenu.showSharePicker(for: url)
                },
                accessibilityLabel: String(localized: "Share"),
                icon: { self.icon }
            )
            .disabled(self.url == nil)
        #else
            if let url = self.url {
                ShareLink(item: url) {
                    self.icon
                        .frame(width: 28, height: 28)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Share"))
            } else {
                PlayerBarIconButton(action: {}, accessibilityLabel: String(localized: "Share"), icon: { self.icon })
                    .disabled(true)
            }
        #endif
    }

    private var icon: some View {
        Image(systemName: "square.and.arrow.up")
            .font(.system(size: 15, weight: .regular))
            .frame(width: 16, height: 16)
            .offset(y: -1)
            .foregroundStyle(.primary)
    }
}

// MARK: - PlayerBarIconButtonMetrics

private enum PlayerBarIconButtonMetrics {
    static let size: CGFloat = 28
    static let cornerRadius: CGFloat = 8
    static let hoverOpacity = 0.08
    static let selectedOpacity = 0.06
}

// MARK: - PlayerBarIconButtonStyle

private struct PlayerBarIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(AppAnimation.quick, value: configuration.isPressed)
    }
}

// MARK: - Accessibility Helpers

private extension View {
    @ViewBuilder
    func playerBarAccessibilityIdentifier(_ identifier: String?) -> some View {
        if let identifier {
            self.accessibilityIdentifier(identifier)
        } else {
            self
        }
    }

    @ViewBuilder
    func playerBarAccessibilityLabel(_ label: String?) -> some View {
        if let label {
            self.accessibilityLabel(label)
        } else {
            self
        }
    }

    @ViewBuilder
    func playerBarAccessibilityValue(_ value: String?) -> some View {
        if let value {
            self.accessibilityValue(value)
        } else {
            self
        }
    }
}
