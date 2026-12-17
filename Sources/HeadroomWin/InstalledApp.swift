#if os(Windows)
import Foundation
import WinSDK

/// Where this copy of Headroom lives on disk, plus the IPC names shared
/// between the tray app (`Headroom.exe`) and the CLI (`headroom-cli.exe`).
public enum InstalledApp {
    /// Named mutex held while the tray app is running.
    public static let singleInstanceMutex = "Local\\Headroom.SingleInstance"
    /// Win32 window class of the tray app's hidden message window.
    public static let trayWindowClass = "HeadroomTrayOwnerWindow"
    /// Message posted by a second launch to pop open the running app's flyout.
    public static let showFlyoutMessage: UINT = UINT(WM_APP + 2)

    /// Full path to the running executable.
    public static var executableURL: URL {
        var buffer = [WCHAR](repeating: 0, count: 32768)
        let len = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        if len > 0 {
            return URL(fileURLWithPath: String(decodingCString: buffer, as: UTF16.self))
        }
        return URL(fileURLWithPath: CommandLine.arguments[0])
    }

    /// The directory holding `Headroom.exe`, `headroom-cli.exe`, and the Swift
    /// runtime DLLs.
    public static var directoryURL: URL {
        executableURL.deletingLastPathComponent()
    }

    /// True while another process holds `singleInstanceMutex`.
    public static func isDesktopAppRunning() -> Bool {
        singleInstanceMutex.withCString(encodedAs: UTF16.self) { wide in
            guard let handle = OpenMutexW(DWORD(SYNCHRONIZE), false, wide) else { return false }
            CloseHandle(handle)
            return true
        }
    }
}
#endif
