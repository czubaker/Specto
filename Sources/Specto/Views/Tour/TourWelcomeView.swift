import SwiftUI

// MARK: - TourWelcomeView

/// The Specto tour's first card, on the first launch and from Help → Specto
/// Tour: what Specto is at a glance, then Show Me Around to have each control
/// pointed out, or Skip Tour (ADR-0067). The iPad's wide window shows it too,
/// listing what the iPad has.
struct TourWelcomeView: View {
    let showMeAround: () -> Void
    let skip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private struct Feature: Identifiable {
        let symbol: String
        let title: String
        var id: String {
            self.symbol
        }
    }

    private var features: [Feature] {
        #if os(iOS)
            // What the iPad has.
            [
                Feature(symbol: "quote.bubble", title: String(localized: "Lyrics")),
                // Chapters, not Picture in Picture: three tiles to a row cut that name short
                // (seen on the iPad, 2026-12-14).
                Feature(symbol: "list.bullet.rectangle", title: String(localized: "Chapters")),
                Feature(symbol: "airplayaudio", title: String(localized: "AirPlay")),
                Feature(symbol: "list.bullet", title: String(localized: "Queue")),
                Feature(symbol: "text.bubble", title: String(localized: "Comments")),
                Feature(symbol: "bubble.left.and.bubble.right", title: String(localized: "Live Chat")),
            ]
        #else
            [
                Feature(symbol: "quote.bubble", title: String(localized: "Lyrics")),
                Feature(symbol: "pip", title: String(localized: "Mini Player")),
                Feature(symbol: "slider.vertical.3", title: String(localized: "Equalizer")),
                Feature(symbol: "airplayaudio", title: String(localized: "AirPlay")),
                Feature(symbol: "puzzlepiece.extension", title: String(localized: "Extensions")),
                Feature(symbol: "dot.radiowaves.left.and.right", title: String(localized: "Scrobbling")),
            ]
        #endif
    }

    private static var subtitle: String {
        #if os(iOS)
            String(localized: "YouTube Music and YouTube in one app.")
        #else
            String(localized: "YouTube Music and YouTube in one Mac app.")
        #endif
    }

    /// The iPad's Help menu is in a menu bar that shows only when asked for.
    private static var whereToFindIt: String {
        #if os(iOS)
            String(localized: "The tour takes under a minute. Find it again in the Help menu, in the menu bar at the top of the screen.")
        #else
            String(localized: "The tour takes under a minute. Find it again in the Help menu.")
        #endif
    }

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 10) {
                // The icon as the system draws it is AppKit's to give.
                #if os(macOS)
                    SpectoAppIcon(size: 88)
                        .scaleEffect(self.appeared ? 1 : 0.8)
                        .opacity(self.appeared ? 1 : 0)
                #endif
                Text(String(localized: "Welcome to Specto"))
                    .font(.largeTitle.weight(.bold))
                Text(Self.subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            self.sources
                .opacity(self.appeared ? 1 : 0)
                .offset(y: self.appeared ? 0 : 8)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(self.features.enumerated()), id: \.element.id) { index, feature in
                    self.featureTile(feature)
                        .opacity(self.appeared ? 1 : 0)
                        .scaleEffect(self.appeared ? 1 : 0.9)
                        .animation(self.tileAnimation(index: index), value: self.appeared)
                }
            }

            VStack(spacing: 10) {
                Button(action: self.showMeAround) {
                    Text(String(localized: "Show Me Around"))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .compatGlassProminentButton()
                .keyboardShortcut(.defaultAction)

                Button(String(localized: "Skip Tour"), action: self.skip)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)

                Text(Self.whereToFindIt)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 32)
        .padding(.bottom, 24)
        .frame(width: 480)
        .task {
            withAnimation(self.reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.3)) {
                self.appeared = true
            }
        }
    }

    /// YouTube Music and YouTube side by side, with the switch between them.
    private var sources: some View {
        HStack(spacing: 12) {
            self.sourceTile(symbol: AppSource.music.icon, title: String(localized: "YouTube Music"))
            Image(systemName: AppSource.switchSymbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
                .symbolEffect(.pulse, options: .repeating, isActive: !self.reduceMotion)
                .accessibilityHidden(true)
            self.sourceTile(symbol: AppSource.video.icon, title: String(localized: "YouTube"))
        }
        .accessibilityElement(children: .combine)
    }

    private func sourceTile(symbol: String, title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(
                    LinearGradient(colors: [.red, .red.opacity(0.75)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            Text(title)
                .font(.callout.weight(.medium))
        }
        .frame(maxWidth: .infinity)
    }

    private func featureTile(_ feature: Feature) -> some View {
        HStack(spacing: 8) {
            Image(systemName: feature.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(feature.title)
                .font(.callout)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func tileAnimation(index: Int) -> Animation? {
        guard !self.reduceMotion else { return nil }
        return .spring(duration: 0.5, bounce: 0.3).delay(0.15 + Double(index) * 0.05)
    }
}

#Preview {
    TourWelcomeView(showMeAround: {}, skip: {})
}
