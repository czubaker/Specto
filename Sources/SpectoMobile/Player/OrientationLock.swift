import UIKit

// MARK: - OrientationLock

/// Which ways the app may be held right now.
///
/// An iPhone turns the full screen player to landscape and back. Asking the scene to rotate is
/// only honored while the app's supported orientations allow nothing else, so the full screen
/// player narrows them here first; `OrientationDelegate` is where UIKit reads them.
@MainActor
enum OrientationLock {
    static var supported: UIInterfaceOrientationMask = .all

    /// Turns an iPhone to `orientations` and holds it there; `nil` lets it turn freely again and
    /// goes back to portrait. An iPad is left however it is held.
    static func hold(_ orientations: UIInterfaceOrientationMask?) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        self.supported = orientations ?? .all
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        // The view controllers take the new orientations on the next pass of the run loop; a
        // request made before that is refused as unsupported.
        Task { @MainActor in
            for scene in scenes {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations ?? .portrait)) { error in
                    DiagnosticsLogger.ui.error("Could not turn the screen: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - OrientationDelegate

final class OrientationDelegate: NSObject, UIApplicationDelegate {
    func application(_: UIApplication, supportedInterfaceOrientationsFor _: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.supported
    }
}
