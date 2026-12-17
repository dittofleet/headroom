#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomDesktop
import HeadroomWin
import WinSDK

extension Updater: AppUpdater {}

/// Keeps the installed Windows app current: delegates update scheduling and
/// state to `DesktopUpdateController`, cleans up rename-aside backups, and
/// handles Windows process relaunch.
@MainActor
final class UpdateController {
    let controller: DesktopUpdateController

    init() {
        let appDir = InstalledApp.directoryURL
        Updater.cleanupOld(in: appDir)
        controller = DesktopUpdateController(
            currentVersion: windowsAppVersion,
            updater: Updater(),
            targetURL: appDir
        )
    }

    var onChange: (() -> Void)? {
        get { controller.onChange }
        set { controller.onChange = newValue }
    }

    func tick(now: Date = Date()) { controller.tick(now: now) }
    func check() { controller.check() }

    /// Spawns a windowless waiter that waits for this PID to exit, then
    /// launches the updated `Headroom.exe` in place.
    func restart() {
        let pid = GetCurrentProcessId()
        let exe = controller.targetURL.appendingPathComponent("Headroom.exe").windowsPath
        let escapedExe = exe.replacingOccurrences(of: "'", with: "''")
        let script = "while (Get-Process -Id \(pid) -ErrorAction SilentlyContinue) { Start-Sleep -Milliseconds 200 }; Start-Process -FilePath '\(escapedExe)'"
        let cmdLine = "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -Command \"\(script)\""

        var si = STARTUPINFOW()
        si.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var pi = PROCESS_INFORMATION()
        var utf16 = Array(cmdLine.utf16) + [0]
        let ok = utf16.withUnsafeMutableBufferPointer { buf in
            CreateProcessW(nil, buf.baseAddress, nil, nil, false, DWORD(CREATE_NO_WINDOW), nil, nil, &si, &pi)
        }
        guard ok else { return }
        CloseHandle(pi.hThread)
        CloseHandle(pi.hProcess)
        PostQuitMessage(0)
    }
}
#endif
