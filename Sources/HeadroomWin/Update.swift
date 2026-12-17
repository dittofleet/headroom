#if os(Windows)
import Foundation
import HeadroomBorrow
import HeadroomCore
import WinSDK

/// Finds the latest GitHub release and swaps it into the installed Windows
/// Headroom folder. Because Windows locks running executables and loaded DLLs
/// against deletion/overwriting (but permits renaming them), replaced files
/// are moved aside into `.headroom-old-<uuid>` and cleaned up on a later start.
public struct Updater: Sendable {
    public static let asset = "Headroom-windows-x64.zip"
    static let oldPrefix = ".headroom-old-"
    static let stagePrefix = ".headroom-stage-"

    public var releases: Releases

    public init(releases: Releases = .github) {
        self.releases = releases
    }

    public func latest() async throws -> Version {
        try await releases.latest()
    }

    /// Removes `.headroom-old-*` and `.headroom-stage-*` leftovers from
    /// previous or interrupted updates once nothing is holding them open.
    public static func cleanupOld(in appDir: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: appDir.path) else { return }
        for name in entries where name.hasPrefix(oldPrefix) || name.hasPrefix(stagePrefix) {
            try? fm.removeItem(at: appDir.appendingPathComponent(name))
        }
    }

    /// Downloads `version`, verifies its contents, and swaps it into `appDir`
    /// using rename-aside so a running copy keeps working until restart.
    /// Any failure during the swap rolls back every moved file.
    public func install(_ version: Version, over appDir: URL) async throws {
        let fm = FileManager.default
        let staging = appDir.appendingPathComponent("\(Self.stagePrefix)\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let download = try await releases.download(Self.asset, of: version, timeout: 5 * 60)
        guard download.count > 20_000, download.count < 250_000_000 else {
            throw UpdateError("Download is an implausible \(download.count) bytes")
        }

        let zip = staging.appendingPathComponent("update.zip")
        try download.write(to: zip)

        let unpacked = staging.appendingPathComponent("unpacked")
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)

        let tarPath = systemTarPath()
        guard await Subprocess.run(tarPath, ["-xf", zip.path, "-C", unpacked.path], timeout: 120) != nil else {
            throw UpdateError("Could not unpack the download")
        }

        let sourceDir = unpacked.appendingPathComponent("Headroom")
        try verify(sourceDir, is: version)

        // Rename current files aside into `.headroom-old-<uuid>` and move the
        // new ones in. Both loops sit inside the rollback block so a failure at
        // any step (e.g. a file locked by antivirus) restores the prior install.
        let backup = appDir.appendingPathComponent("\(Self.oldPrefix)\(UUID().uuidString)")
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)

        let newEntries = try fm.contentsOfDirectory(atPath: sourceDir.path)
        var movedNew: [String] = []
        do {
            for name in newEntries {
                let dest = appDir.appendingPathComponent(name)
                if fm.fileExists(atPath: dest.path) {
                    try fm.moveItem(at: dest, to: backup.appendingPathComponent(name))
                }
            }
            for name in newEntries {
                let src = sourceDir.appendingPathComponent(name)
                let dest = appDir.appendingPathComponent(name)
                try fm.moveItem(at: src, to: dest)
                movedNew.append(name)
            }
        } catch {
            // Remove any partially moved new files, then restore everything backed up.
            for name in movedNew {
                try? fm.removeItem(at: appDir.appendingPathComponent(name))
            }
            if let backed = try? fm.contentsOfDirectory(atPath: backup.path) {
                for name in backed {
                    let dest = appDir.appendingPathComponent(name)
                    try? fm.removeItem(at: dest)
                    try? fm.moveItem(at: backup.appendingPathComponent(name), to: dest)
                }
            }
            if (try? fm.contentsOfDirectory(atPath: backup.path))?.isEmpty == true {
                try? fm.removeItem(at: backup)
            }
            throw error
        }

        Self.updateInstalledAppsVersion(version, appDir: appDir)
        // What is still running stays until `cleanupOld` on a later start.
        try? fm.removeItem(at: backup)
    }

    func verify(_ dir: URL, is version: Version) throws {
        let fm = FileManager.default
        let exe = dir.appendingPathComponent("Headroom.exe")
        guard fm.fileExists(atPath: exe.path) else {
            throw UpdateError("Download is missing Headroom.exe")
        }
        let versionFile = dir.appendingPathComponent("version.txt")
        guard let raw = try? String(contentsOf: versionFile, encoding: .utf8),
              Version(raw.trimmingCharacters(in: .whitespacesAndNewlines)) == version
        else {
            throw UpdateError("Download is not \(version)")
        }
    }

    private func systemTarPath() -> String {
        let sysRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        return "\(sysRoot)\\System32\\tar.exe"
    }

    /// Keeps Windows Installed Apps (`DisplayVersion`) in sync when the
    /// uninstall entry points at `appDir`.
    private static func updateInstalledAppsVersion(_ version: Version, appDir: URL) {
        let subkey = "Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Headroom"
        // Only touch the entry if it belongs to this install directory.
        guard let location = Registry.string(subkey, "InstallLocation"),
              URL(fileURLWithPath: location).windowsPath.lowercased() == appDir.windowsPath.lowercased()
        else { return }

        let display = version.description.hasPrefix("v") ? String(version.description.dropFirst()) : version.description
        Registry.setString(subkey, "DisplayVersion", display)
    }
}
#endif
