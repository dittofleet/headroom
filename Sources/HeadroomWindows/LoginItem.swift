#if os(Windows)
import Foundation
import HeadroomWin
import WinSDK

/// Manages Start at Login via the user's `Run` registry key.
enum LoginItem {
    private static let runSubkey = "Software\\Microsoft\\Windows\\CurrentVersion\\Run"
    private static let valueName = "Headroom"

    static var isEnabled: Bool {
        Registry.string(runSubkey, valueName)?.isEmpty == false
    }

    static func set(enabled: Bool) throws {
        let status = enabled
            ? Registry.setString(runSubkey, valueName, "\"\(InstalledApp.executableURL.windowsPath)\"")
            : Registry.delete(runSubkey, valueName)
        guard status == ERROR_SUCCESS || (!enabled && status == ERROR_FILE_NOT_FOUND) else {
            throw NSError(domain: "HeadroomLoginItem", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Could not change the Startup registry value"])
        }
    }
}
#endif
