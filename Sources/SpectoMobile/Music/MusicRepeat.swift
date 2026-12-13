import Observation
import SwiftUI

// MARK: - MusicRepeat

/// Whether the music player goes round: the list again when it has run out, or the one song
/// again and again. The Mac's three modes in the Mac's order, kept between launches.
@MainActor
@Observable
final class MusicRepeat {
    enum Mode: String {
        case off
        case all
        case one

        var title: String {
            switch self {
            case .off: String(localized: "Repeat Off")
            case .all: String(localized: "Repeat All")
            case .one: String(localized: "Repeat One")
            }
        }
    }

    static let shared = MusicRepeat()

    private static let key = "settings.mobile.music.repeat"

    private(set) var mode: Mode

    private init() {
        self.mode = UserDefaults.standard.string(forKey: Self.key).flatMap(Mode.init(rawValue:)) ?? .off
    }

    /// Off, then the list, then the one song, then off again.
    func advance() {
        self.mode = switch self.mode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        UserDefaults.standard.set(self.mode.rawValue, forKey: Self.key)
    }
}

// MARK: - MusicRepeatButton

/// The music player's Repeat: a tap goes to the next mode. On, it takes the accent, and shows a
/// one for the one song.
struct MusicRepeatButton: View {
    @State private var repeats = MusicRepeat.shared

    var body: some View {
        let mode = self.repeats.mode
        Button {
            HapticService.toggle()
            self.repeats.advance()
        } label: {
            Image(systemName: mode == .one ? "repeat.1" : "repeat")
                .font(.title3.weight(.medium))
                .foregroundStyle(mode == .off ? AnyShapeStyle(.primary) : AnyShapeStyle(PackageResourceLookup.brandAccent))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.pressableSymbol)
        .accessibilityLabel(String(localized: "Repeat"))
        .accessibilityValue(mode.title)
    }
}
