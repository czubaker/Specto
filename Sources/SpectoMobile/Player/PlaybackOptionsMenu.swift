import SwiftUI
import UIKit

// MARK: - PlaybackOptionsButton

/// The gear over the video. Its menu has speed, quality, captions and audio track, as the player
/// reports them for the current video, and the sleep timer.
///
/// A UIKit button, because the controls over the video stay for as long as the menu is open,
/// and only UIKit says when a menu opens and when it closes: SwiftUI's `Menu` does not.
struct PlaybackOptionsButton: UIViewRepresentable {
    let player: YouTubePlayerService
    /// What the menu leaves out, because the iPad's player bar under the page has it.
    var leavingOut: Set<Choices> = []
    /// Called with true as the menu opens and with false as it closes.
    let onMenuVisibilityChange: (Bool) -> Void

    /// The menu's parts.
    enum Choices: CaseIterable {
        case speed, quality, captions, audioTrack, sleepTimer

        /// The player bar's item with the same choices.
        var barItem: YouTubePlayerBarItem {
            switch self {
            case .speed: .playbackSpeed
            case .quality: .quality
            case .captions: .captions
            case .audioTrack: .audioTrack
            case .sleepTimer: .sleepTimer
            }
        }
    }

    /// Whether the menu would have anything in it.
    @MainActor
    static func hasChoices(player: YouTubePlayerService, leavingOut: Set<Choices>) -> Bool {
        // The sleep timer is always there, unless the bar has it.
        guard leavingOut.contains(.sleepTimer) else { return true }
        return !PlaybackOptions.elements(player: player, leavingOut: leavingOut).isEmpty
    }

    func makeUIView(context: Context) -> MenuReportingButton {
        let button = MenuReportingButton(type: .system)
        let symbol = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        button.setImage(UIImage(systemName: "gearshape.fill", withConfiguration: symbol), for: .normal)
        button.tintColor = .white
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = String(localized: "Video Settings")
        let player = self.player
        let current = context.coordinator
        current.leavingOut = self.leavingOut
        // Made anew each time the menu opens, from what the player reports then.
        button.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { completion in
                completion(PlaybackOptions.elements(player: player, leavingOut: current.leavingOut))
            },
        ])
        button.onMenuVisibilityChange = self.onMenuVisibilityChange
        return button
    }

    func updateUIView(_ button: MenuReportingButton, context: Context) {
        button.onMenuVisibilityChange = self.onMenuVisibilityChange
        context.coordinator.leavingOut = self.leavingOut
    }

    func makeCoordinator() -> Current {
        Current()
    }

    /// What the menu leaves out as it opens: the menu itself is set once, so an open one stays.
    final class Current {
        var leavingOut: Set<Choices> = []
    }

    func sizeThatFits(_: ProposedViewSize, uiView _: MenuReportingButton, context _: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }
}

// MARK: - MenuReportingButton

/// A button that says when its menu opens and when it closes.
final class MenuReportingButton: UIButton {
    var onMenuVisibilityChange: ((Bool) -> Void)?

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        self.onMenuVisibilityChange?(true)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        self.onMenuVisibilityChange?(false)
    }
}

// MARK: - PlaybackOptions

/// What the gear's menu holds.
@MainActor
private enum PlaybackOptions {
    /// One choice of a submenu: its name, whether it is the one in force, and what picks it.
    struct Choice {
        let title: String
        let isOn: Bool
        let pick: () -> Void
    }

    static func elements(player: YouTubePlayerService, leavingOut: Set<PlaybackOptionsButton.Choices> = []) -> [UIMenuElement] {
        var elements: [UIMenuElement] = []
        if !player.playbackRateOptions.isEmpty, !leavingOut.contains(.speed) {
            elements.append(self.submenu(
                String(localized: "Playback speed"),
                systemImage: "gauge.with.dots.needle.67percent",
                choices: player.playbackRateOptions.map { rate in
                    Choice(title: YouTubePlaybackRate.displayName(for: rate), isOn: rate == player.playbackRate) {
                        player.selectPlaybackRate(rate)
                    }
                }
            ))
        }
        if !player.qualityLevels.isEmpty, !leavingOut.contains(.quality) {
            elements.append(self.submenu(
                String(localized: "Video quality"),
                systemImage: "sparkles.tv",
                choices: player.qualityLevels.map { level in
                    // The picked quality, or Auto, as the bar's menu ticks it (`YouTubePlayerBarMenus`).
                    Choice(title: YouTubeQuality.displayName(for: level), isOn: level == Self.tickedQuality(player)) {
                        player.selectQuality(level)
                    }
                }
            ))
        }
        if !player.captionTracks.isEmpty, !leavingOut.contains(.captions) {
            let off = Choice(title: String(localized: "Off"), isOn: player.activeCaptionLanguageCode == nil) {
                player.selectCaptionTrack(languageCode: nil)
            }
            elements.append(self.submenu(
                String(localized: "Closed captions"),
                systemImage: "captions.bubble",
                choices: [off] + player.captionTracks.map { track in
                    Choice(title: track.displayName, isOn: track.languageCode == player.activeCaptionLanguageCode) {
                        player.selectCaptionTrack(languageCode: track.languageCode)
                    }
                }
            ))
        }
        if player.audioTracks.count > 1, !leavingOut.contains(.audioTrack) {
            elements.append(self.submenu(
                String(localized: "Audio track"),
                systemImage: "waveform",
                choices: player.audioTracks.map { track in
                    Choice(title: track.displayName, isOn: track.id == player.activeAudioTrackID) {
                        player.selectAudioTrack(id: track.id)
                    }
                }
            ))
        }
        if !leavingOut.contains(.sleepTimer) {
            elements.append(self.sleepTimer())
        }
        return elements
    }

    /// The quality that is ticked: the one picked, or Auto while none is, whatever the player
    /// plays at the moment. Without an Auto row, the one it plays.
    private static func tickedQuality(_ player: YouTubePlayerService) -> String? {
        if let pinned = player.userPinnedQuality {
            return pinned
        }
        return player.qualityLevels.contains("auto") ? "auto" : player.currentQuality
    }

    /// A submenu of choices of which one is in force, named under the submenu's title: what a
    /// SwiftUI picker is in a menu.
    private static func submenu(_ title: String, systemImage: String, choices: [Choice]) -> UIMenu {
        let menu = UIMenu(
            title: title,
            image: UIImage(systemName: systemImage),
            children: choices.map { choice in
                UIAction(title: choice.title, state: choice.isOn ? .on : .off) { _ in
                    choice.pick()
                }
            }
        )
        menu.subtitle = choices.first(where: \.isOn)?.title
        return menu
    }

    /// The sleep timer's choices, as `SleepTimerMenuContent` has them: the one in force is
    /// checked, and picking it again turns the timer off.
    private static func sleepTimer() -> UIMenu {
        let timer = SleepTimer.shared
        let endOfItem = timer.nowPlaying?()?.isVideo == true
            ? String(localized: "When the Current Video Ends")
            : String(localized: "When the Current Track Ends")
        var settings: [(title: String, setting: SleepTimer.Setting)] = SleepTimer.presets.map { minutes in
            (title: SleepTimer.title(forMinutes: minutes), setting: SleepTimer.Setting.minutes(minutes))
        }
        settings.append((title: endOfItem, setting: SleepTimer.Setting.endOfItem))
        let choices = settings.map { item in
            UIAction(title: item.title, state: timer.setting == item.setting ? .on : .off) { _ in
                if timer.setting == item.setting {
                    timer.cancel()
                } else {
                    timer.start(item.setting)
                }
            }
        }

        var children: [UIMenuElement] = []
        if timer.isActive {
            let turnOff = UIAction(title: String(localized: "Turn Off Sleep Timer")) { _ in
                timer.cancel()
            }
            children.append(UIMenu(options: .displayInline, children: [turnOff]))
        }
        children.append(UIMenu(options: .displayInline, children: choices))

        let menu = UIMenu(
            title: String(localized: "Sleep Timer"),
            image: UIImage(systemName: timer.isActive ? "moon.zzz.fill" : "moon.zzz"),
            children: children
        )
        // What the timer is set to, under the title.
        switch timer.setting {
        case nil:
            break
        case .minutes:
            menu.subtitle = timer.remaining.map { String(localized: "Pausing in \(SleepTimer.formatted($0))") }
        case .endOfItem:
            menu.subtitle = endOfItem
        }
        return menu
    }
}

// MARK: - SleepTimerButton

/// The sleep timer on the music player's page: a moon, filled and tinted while the timer runs,
/// with its choices in a menu.
struct SleepTimerButton: View {
    @State private var timer = SleepTimer.shared

    var body: some View {
        Menu {
            SleepTimerMenuContent()
        } label: {
            Image(systemName: self.timer.isActive ? "moon.zzz.fill" : "moon.zzz")
                .font(.title3.weight(.medium))
                .foregroundStyle(self.timer.isActive ? AnyShapeStyle(PackageResourceLookup.brandAccent) : AnyShapeStyle(.primary))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(String(localized: "Sleep Timer"))
        .accessibilityAddTraits(self.timer.isActive ? .isSelected : [])
    }
}
