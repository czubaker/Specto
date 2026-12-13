import AVKit
import SwiftUI

// MARK: - IPadPlayerBarAirPlayButton

/// The bar's AirPlay item on iPad, as the video's own AirPlay button (`PlayerOverlay`): for the
/// web player WebKit's picker for its video, for the iPad's own player the system's route button,
/// which opens its list of speakers and screens itself, drawn as the bar's other icons are.
struct IPadPlayerBarAirPlayButton: View {
    @Environment(YouTubePlayerService.self) private var player
    @State private var playback = MobilePlaybackController.shared

    var body: some View {
        if self.playback.engine == .web {
            PlayerBarIconButton(
                action: { self.player.showAirPlayPicker() },
                accessibilityLabel: String(localized: "AirPlay"),
                icon: { self.icon }
            )
            .disabled(self.player.currentVideo == nil)
        } else {
            self.routePicker
        }
    }

    private var icon: some View {
        Image(systemName: "airplayvideo")
            .font(.system(size: 16, weight: .regular))
            .frame(width: 16, height: 16)
            .foregroundStyle(.primary)
    }

    private var routePicker: some View {
        ZStack {
            self.icon
                .accessibilityHidden(true)
            // The system's button takes the tap; its own glyph is clear, so the icon above shows.
            ClearRoutePickerButton()
                .frame(width: 28, height: 28)
                // `disabled` doesn't reach a UIKit view: without a video it takes no taps.
                .allowsHitTesting(self.player.currentVideo != nil)
                .accessibilityLabel(String(localized: "AirPlay"))
        }
        .frame(width: 28, height: 28)
        .opacity(self.player.currentVideo == nil ? 0.38 : 1)
        .disabled(self.player.currentVideo == nil)
    }
}

// MARK: - ClearRoutePickerButton

/// `AVRoutePickerView` with its glyph hidden, so a SwiftUI icon can show through.
private struct ClearRoutePickerButton: UIViewRepresentable {
    func makeUIView(context _: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .clear
        view.activeTintColor = .clear
        view.prioritizesVideoDevices = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_: AVRoutePickerView, context _: Context) {}
}

// MARK: - IPadPlayerBarPictureInPictureButton

/// The bar's Picture in Picture item on iPad: the system's Picture in Picture, in whichever player
/// plays the video. On the Mac the same item pops the video out into its own window, which on a
/// wide iPad window would be the mini player the window doesn't show.
struct IPadPlayerBarPictureInPictureButton: View {
    @Environment(YouTubePlayerService.self) private var player
    private let playback = MobilePlaybackController.shared

    var body: some View {
        let isActive = self.playback.isPictureInPictureActive
        PlayerBarIconButton(
            action: { self.playback.togglePictureInPicture() },
            isSelected: isActive,
            accessibilityID: AccessibilityID.YouTubeContent.watchPictureInPicture,
            accessibilityLabel: isActive
                ? String(localized: "Pop video back into Specto")
                : String(localized: "Picture in Picture"),
            icon: {
                Image(systemName: isActive ? "pip.exit" : "pip.enter")
                    .font(.system(size: 15, weight: .regular))
                    .frame(width: 13, height: 14)
                    .foregroundStyle(isActive ? PackageResourceLookup.brandAccent : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        )
        .disabled(self.player.currentVideo == nil || !self.playback.canUsePictureInPicture)
    }
}

// MARK: - IPadPictureInPictureMenuItem

/// Picture in Picture placed in the gear menu, on iPad.
struct IPadPictureInPictureMenuItem: View {
    @Environment(YouTubePlayerService.self) private var player
    private let playback = MobilePlaybackController.shared

    var body: some View {
        let isActive = self.playback.isPictureInPictureActive
        Button {
            self.playback.togglePictureInPicture()
        } label: {
            Label(
                isActive ? String(localized: "Pop video back into Specto") : String(localized: "Picture in Picture"),
                systemImage: isActive ? "pip.exit" : "pip.enter"
            )
        }
        .disabled(self.player.currentVideo == nil || !self.playback.canUsePictureInPicture)
    }
}

// MARK: - IPadPlayerBarGlassContainer

/// The iPad bar's stand-in for the Mac's glass container: none. The bar's glass sits behind its
/// items, so that each menu opens from its own button, and a glass container draws that glass over
/// the items.
struct IPadPlayerBarGlassContainer<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        self.content()
    }
}
