#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomWin
import WinSDK

/// `headroom update` on Windows: installs the latest release into the Headroom
/// folder, then restarts the running tray app if it is still running an older
/// copy (including one already updated in the background).
enum WinAppUpdate {
    static func run() async {
        guard let current = Version(windowsAppVersion) else {
            fail("a copy built from source doesn't update itself. Pull and rebuild with scripts/build-windows.ps1.")
        }

        let updater = Updater()
        let appDir = InstalledApp.directoryURL
        print("Checking for updates...")
        var updated = false
        var targetVersion = current
        do {
            let latest = try await updater.latest()
            if current < latest {
                print("Downloading \(latest)...")
                try await updater.install(latest, over: appDir)
                print("Updated \(current) -> \(latest)")
                updated = true
                targetVersion = latest
            } else {
                print("Already at latest version: \(current)")
            }
        } catch {
            fail(error.localizedDescription)
        }

        await restartIfOutdated(appDir: appDir, expectedVersion: targetVersion, force: updated)
    }

    private static func restartIfOutdated(appDir: URL, expectedVersion: Version, force: Bool) async {
        let hwnd: HWND? = InstalledApp.trayWindowClass.withCString(encodedAs: UTF16.self) { cls in
            FindWindowW(cls, nil)
        }
        guard let hwnd else { return }

        if !force {
            var titleBuf = [WCHAR](repeating: 0, count: 128)
            let len = GetWindowTextW(hwnd, &titleBuf, Int32(titleBuf.count))
            let title = len > 0 ? String(decodingCString: titleBuf, as: UTF16.self) : ""
            let runningVersion = title.split(separator: " ").last.flatMap { Version(String($0)) }
            if runningVersion == expectedVersion {
                return
            }
        }

        var pid: DWORD = 0
        GetWindowThreadProcessId(hwnd, &pid)
        guard pid != 0 else { return }

        print("Restarting Headroom...")
        PostMessageW(hwnd, UINT(WM_CLOSE), 0, 0)

        if let handle = OpenProcess(DWORD(SYNCHRONIZE), false, pid) {
            _ = WaitForSingleObject(handle, 5000)
            CloseHandle(handle)
        }

        let exe = appDir.appendingPathComponent("Headroom.exe").windowsPath
        "open".withCString(encodedAs: UTF16.self) { verb in
            exe.withCString(encodedAs: UTF16.self) { target in
                _ = ShellExecuteW(nil, verb, target, nil, nil, SW_SHOWNORMAL)
            }
        }
    }
}
#endif
