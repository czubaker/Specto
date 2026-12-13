import SwiftUI
import UIKit

// MARK: - PressableButtonStyle

/// How a card, a row or a symbol answers a finger: it gives a little while it is held, and
/// springs back when let go.
///
/// It stands in for the plain style, which only dims, wherever a tap opens or plays something.
/// Like the plain style it leaves the label's colors alone.
struct PressableButtonStyle: ButtonStyle {
    /// How small the label gets while pressed. A wide row gives less than a card, a symbol more.
    var pressedScale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        Pressed(configuration: configuration, pressedScale: self.pressedScale)
    }

    private struct Pressed: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        let configuration: Configuration
        let pressedScale: CGFloat

        var body: some View {
            let isPressed = self.configuration.isPressed
            self.configuration.label
                .scaleEffect(isPressed && !self.reduceMotion ? self.pressedScale : 1)
                .opacity(isPressed ? 0.7 : 1)
                // Down at once, so a quick tap is felt too; back with a little spring.
                .animation(isPressed ? .easeOut(duration: 0.1) : .spring(duration: 0.4, bounce: 0.35), value: isPressed)
        }
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    /// A card: a video, an album, a playlist.
    static var pressable: PressableButtonStyle {
        PressableButtonStyle()
    }

    /// A row as wide as the screen, which would visibly leave its neighbours at a card's scale.
    static var pressableRow: PressableButtonStyle {
        PressableButtonStyle(pressedScale: 0.98)
    }

    /// A symbol on its own: Play, Next, Close.
    static var pressableSymbol: PressableButtonStyle {
        PressableButtonStyle(pressedScale: 0.84)
    }
}

// MARK: - Arrival

/// Brings a page's content in softly once it has loaded: it fades in while it rises a few
/// points, in place of standing there all at once where the spinner was.
private struct Arrival: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The content is on the page, and not the spinner, an error or "nothing here".
    let isHere: Bool

    /// The content has been brought in. A page that starts with its content, kept from an
    /// earlier visit, shows it as it is.
    @State private var hasArrived: Bool

    init(isHere: Bool) {
        self.isHere = isHere
        self._hasArrived = State(initialValue: isHere)
    }

    func body(content: Content) -> some View {
        let isOnItsWay = self.isHere && !self.hasArrived
        content
            .opacity(isOnItsWay ? 0 : 1)
            .offset(y: isOnItsWay && !self.reduceMotion ? 16 : 0)
            .onChange(of: self.isHere) { _, isHere in
                if isHere {
                    withAnimation(.smooth(duration: 0.4)) {
                        self.hasArrived = true
                    }
                } else {
                    // Emptied by a refresh: the next content comes in the same way.
                    self.hasArrived = false
                }
            }
    }
}

extension View {
    /// Brings this view's content in softly at the moment `isHere` turns true: put it on the
    /// view that holds both the content and what stands in for it while it loads.
    func arrives(_ isHere: Bool) -> some View {
        self.modifier(Arrival(isHere: isHere))
    }
}

// MARK: - PageOverPage

/// One whole page taking another's place over something that must not show through.
///
/// Two pages that fade across each other are both half see-through half way, and what lies
/// under them shows: under a video's page that is the tabs. So the new page fades in over the
/// old one, which stays whole until the new one is, and then goes. The new page has to lie
/// over the old one for it (`zIndex`).
enum PageOverPage {
    static let duration = 0.3
}

extension AnyTransition {
    static var pageOverPage: AnyTransition {
        .asymmetric(
            insertion: .opacity,
            removal: .opacity.animation(.linear(duration: 0.05).delay(PageOverPage.duration))
        )
    }
}

// MARK: - WindowDissolve

/// A change of everything in the window at once, shown as one picture fading into another.
@MainActor
enum WindowDissolve {
    /// Makes `change`, and lets what was on screen fade away over what it leaves there.
    ///
    /// For the switch between YouTube and YouTube Music: every tab and the tab bar's own
    /// buttons are replaced in one step, so there is nothing that could move from an old place
    /// to a new one. A picture of the window as it was is laid over it and fades out.
    static func over(_ change: () -> Void) {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        guard let window, let picture = window.snapshotView(afterScreenUpdates: false) else {
            change()
            return
        }
        picture.isUserInteractionEnabled = false
        window.addSubview(picture)
        change()
        UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseInOut]) {
            picture.alpha = 0
        } completion: { _ in
            picture.removeFromSuperview()
        }
    }
}
