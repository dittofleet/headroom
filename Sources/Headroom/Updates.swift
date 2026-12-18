import AppKit
import HeadroomCore
import HeadroomDesktop
import HeadroomMac

extension Updater: AppUpdater {}

/// Keeps the installed macOS app current: delegates update scheduling and state
/// to `DesktopUpdateController` and handles macOS process relaunch.
@MainActor
final class UpdateController {
    let controller: DesktopUpdateController

    init() {
        let appURL = InstalledApp.url
        let updater: (any AppUpdater)?
        if let bundleID = Bundle.main.bundleIdentifier, appURL.pathExtension == "app",
           let release = Updater.release(bundleID: bundleID) {
            updater = release
        } else {
            updater = nil
        }
        controller = DesktopUpdateController(
            currentVersion: appVersion,
            updater: updater,
            targetURL: appURL
        )
    }

    var onChange: (() -> Void)? {
        get { controller.onChange }
        set { controller.onChange = newValue }
    }

    func tick(now: Date = Date()) { controller.tick(now: now) }
    func check() { controller.check() }

    /// Start the copy now on disk in place of this one.
    func restart() {
        // Reopen once this copy is gone, since a second instance refuses to
        // run beside the first. In the background, so it doesn't take focus.
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open -g \"$2\"", "sh", "\(getpid())", controller.targetURL.path]
        guard (try? waiter.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
