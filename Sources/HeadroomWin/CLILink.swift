#if os(Windows)
import Foundation
import HeadroomCore
import WinSDK

/// Manages the `headroom` command shims in `%USERPROFILE%\.local\bin` pointing
/// at `headroom-cli.exe` inside the Headroom install directory. Using shims
/// avoids admin/Developer Mode symlink requirements and keeps `headroom-cli.exe`
/// next to its sibling Swift runtime DLLs.
public struct CLILink: Sendable {
    public enum State: Equatable, Sendable {
        /// Installed and pointing at this copy of Headroom.
        case installed
        /// Installed by Headroom, but pointing at another copy (e.g. moved).
        case stale
        /// Something else sits at that path. Only replace when asked.
        case foreign
        case missing
    }

    public static let marker = "Managed by Headroom"
    public static let userBinDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")

    public let appDir: URL
    public let binDir: URL

    public init(appDir: URL, binDir: URL = Self.userBinDir) {
        self.appDir = appDir
        self.binDir = binDir
    }

    /// The `headroom-cli.exe` shipped beside `Headroom.exe`.
    public var binary: URL { appDir.appendingPathComponent("headroom-cli.exe") }
    /// Windows cmd/PowerShell shim.
    public var cmdShim: URL { binDir.appendingPathComponent("headroom.cmd") }
    /// POSIX/Git Bash shim.
    public var shShim: URL { binDir.appendingPathComponent("headroom") }

    public var state: State {
        let fm = FileManager.default
        guard fm.fileExists(atPath: cmdShim.path) else {
            return fm.fileExists(atPath: shShim.path) ? (isOurs(shShim) ? .stale : .foreign) : .missing
        }
        guard let content = try? String(contentsOf: cmdShim, encoding: .utf8), content.contains(Self.marker) else {
            return .foreign
        }
        let expected = expectedCmdContent()
        return normalizeNewlines(content) == normalizeNewlines(expected) ? .installed : .stale
    }

    public func install(replacing: Bool = false, updatePath: Bool = true) throws {
        if state == .foreign && !replacing {
            throw NSError(domain: "HeadroomCLILink", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(cmdShim.path) already exists and was not installed by Headroom"])
        }
        try AtomicFile.write(Data(expectedCmdContent().utf8), to: cmdShim)
        // Also write a Git Bash / MSYS2 wrapper if no foreign `headroom` sits there.
        if !FileManager.default.fileExists(atPath: shShim.path) || isOurs(shShim) || replacing {
            try AtomicFile.write(Data(expectedShContent().utf8), to: shShim)
        }
        if updatePath {
            ensureBinDirOnUserPath()
        }
    }

    public func uninstall() throws {
        let fm = FileManager.default
        for file in [cmdShim, shShim] where fm.fileExists(atPath: file.path) && isOurs(file) {
            try fm.removeItem(at: file)
        }
    }

    public func repairIfStale() {
        if state == .stale {
            try? install(updatePath: false)
        }
    }

    private func isOurs(_ url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return text.contains(Self.marker)
    }

    private func normalizeNewlines(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func expectedCmdContent() -> String {
        let exe = cmdExecutablePath(binary)
        return "@echo off\r\nrem \(Self.marker)\r\n\"\(exe)\" %*\r\n"
    }

    /// Uses `%LOCALAPPDATA%\...` when the executable lives under `%LOCALAPPDATA%`
    /// so `cmd.exe` resolves non-ASCII usernames cleanly regardless of the
    /// console's active code page (437, 1252, 65001, etc.).
    func cmdExecutablePath(_ url: URL) -> String {
        let exe = url.windowsPath
        if let localAppData = ProcessInfo.processInfo.environment["LOCALAPPDATA"], !localAppData.isEmpty {
            let root = URL(fileURLWithPath: localAppData).windowsPath.trimmingCharacters(in: CharacterSet(charactersIn: "\\"))
            let prefix = root + "\\"
            if exe.lowercased().hasPrefix(prefix.lowercased()) {
                return "%LOCALAPPDATA%\\" + String(exe.dropFirst(prefix.count))
            }
        }
        return exe
    }

    private func expectedShContent() -> String {
        let exe = binary.windowsPath.replacingOccurrences(of: "\\", with: "/")
        return "#!/bin/sh\n# \(Self.marker)\nexec \"\(exe)\" \"$@\"\n"
    }

    /// Adds `binDir` to `HKCU\Environment\Path` if absent, preserving
    /// unexpanded variables like `%USERPROFILE%`.
    public func ensureBinDirOnUserPath() {
        let dir = binDir.windowsPath
        let path = Registry.read("Environment", "Path")
        // Any other error: leave the PATH alone rather than overwrite it.
        guard path.status == ERROR_SUCCESS || path.status == ERROR_FILE_NOT_FOUND else { return }
        let existing = path.string ?? ""

        let entries = existing.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }
        if entries.contains(where: { $0.lowercased() == dir.lowercased() }) {
            return
        }

        let updated = ([existing.trimmingCharacters(in: CharacterSet(charactersIn: ";")), dir].filter { !$0.isEmpty }).joined(separator: ";")
        let type = path.type == DWORD(REG_SZ) ? path.type : DWORD(REG_EXPAND_SZ)
        if Registry.setString("Environment", "Path", updated, type: type) == ERROR_SUCCESS {
            "Environment".withCString(encodedAs: UTF16.self) { envPtr in
                var result: DWORD_PTR = 0
                _ = SendMessageTimeoutW(
                    HWND(bitPattern: 0xFFFF), // HWND_BROADCAST
                    UINT(WM_SETTINGCHANGE),
                    0,
                    LPARAM(Int(bitPattern: envPtr)),
                    UINT(SMTO_ABORTIFHUNG),
                    1000,
                    &result
                )
            }
        }
    }
}
#endif
