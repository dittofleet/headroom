#if os(macOS)
import AppKit
import HeadroomBorrow
import HeadroomCore
import HeadroomMac

/// `headroom update` on a Mac: installs the latest release over the app this
/// command is part of, as the app's own updates do, then restarts Headroom
/// if it is still running an older copy, such as one waiting on "Restart to
/// Update".
enum AppUpdate {
    static func run() async {
        guard let bundleID = Bundle(url: app)?.bundleIdentifier, let current = Version(version),
              let updater = Updater.release(bundleID: bundleID)
        else { fail("a copy built from source doesn't update itself. Pull and run `make install` again.") }

        print("Checking for updates...")
        do {
            let latest = try await updater.latest()
            if current < latest {
                print("Downloading \(latest)...")
                try await updater.install(latest, over: app)
                print("Updated \(current) -> \(latest)")
            } else {
                print("Already at latest version: \(current)")
            }
        } catch {
            fail(error.localizedDescription)
        }
        await restartIfOutdated(bundleID: bundleID)
    }

    /// An install leaves the running app on the old binary until it restarts.
    /// Its executable changing since launch says one happened: ctime, as
    /// unpacking keeps the zip's modification times.
    static func restartIfOutdated(bundleID: String) async {
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { $0.bundleURL?.path == app.path }),
              let launched = running.launchDate,
              let replaced = try? app.appendingPathComponent("Contents/MacOS/Headroom").resourceValues(forKeys: [.attributeModificationDateKey]).attributeModificationDate,
              replaced > launched
        else { return }

        print("Restarting Headroom...")
        guard running.terminate() else { fail("couldn't quit Headroom. Quit and open it to finish the update.") }
        while kill(running.processIdentifier, 0) == 0 { try? await Task.sleep(for: .milliseconds(200)) }
        _ = await Subprocess.run("/usr/bin/open", [app.path])
    }
}
#endif
