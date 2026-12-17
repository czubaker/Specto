import UIKit

// MARK: - CookieBackupOnLeave

/// Writes a cookie backup that is still waiting out its few seconds as Specto leaves the screen.
/// iOS suspends the app soon after, and may end it there: a change the backup never got, such as
/// Google rotating the session's cookies, would sign the account out at the next launch
/// (`StartupCookieChoice`). A background task keeps the app running while it writes.
@MainActor
enum CookieBackupOnLeave {
    /// How long leaving may wait for the backup.
    static let timeout: Duration = .seconds(5)

    private static var observer: NSObjectProtocol?

    /// Starts watching; once, from the app's start, so it holds without a window too.
    static func start(webKit: WebKitManager) {
        guard self.observer == nil else { return }
        self.observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                self.flush(webKit)
            }
        }
    }

    private static func flush(_ webKit: WebKitManager) {
        guard webKit.hasPendingCookieBackup else { return }
        let task = BackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask(withName: "Cookie backup") {
            MainActor.assumeIsolated {
                task.end()
            }
        }
        Task { @MainActor in
            await webKit.flushPendingCookieBackup(within: self.timeout)
            task.end()
        }
    }
}

// MARK: - BackgroundTask

/// The time iOS gives the backup, ended once: by the backup or by iOS.
@MainActor
private final class BackgroundTask {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard self.id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(self.id)
        self.id = .invalid
    }
}
