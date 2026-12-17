#if os(Windows)
import Foundation
import Testing
import WinSDK
@testable import HeadroomBorrow
@testable import HeadroomCore
@testable import HeadroomWin

@Test func cliLinkLifecycleAndForeignProtection() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-clilink-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let appA = root.appendingPathComponent("AppA")
    let appB = root.appendingPathComponent("AppB")
    let bin = root.appendingPathComponent("bin")
    try FileManager.default.createDirectory(at: appA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: appB, withIntermediateDirectories: true)
    try Data().write(to: appA.appendingPathComponent("headroom-cli.exe"))
    try Data().write(to: appB.appendingPathComponent("headroom-cli.exe"))

    let linkA = CLILink(appDir: appA, binDir: bin)
    #expect(linkA.state == .missing)

    // Foreign file is detected and refused unless replacing is true.
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    try Data("@echo off\r\necho other tool\r\n".utf8).write(to: linkA.cmdShim)
    #expect(linkA.state == .foreign)
    #expect(throws: (any Error).self) { try linkA.install(replacing: false, updatePath: false) }

    // Replacing installs our shims.
    try linkA.install(replacing: true, updatePath: false)
    #expect(linkA.state == .installed)
    #expect(FileManager.default.fileExists(atPath: linkA.shShim.path))

    // Moving the app makes the shim stale, and repairIfStale repoints it.
    let linkB = CLILink(appDir: appB, binDir: bin)
    #expect(linkB.state == .stale)
    linkB.repairIfStale()
    #expect(linkB.state == .installed)

    // Uninstall removes only our managed shims.
    try linkB.uninstall()
    #expect(linkB.state == .missing)
    #expect(!FileManager.default.fileExists(atPath: linkB.shShim.path))
}

@Test func updaterVerifiesAndSwapsZipInPlace() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-updater-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }

    let installed = root.appendingPathComponent("Installed")
    let payload = root.appendingPathComponent("Payload/Headroom")
    let server = root.appendingPathComponent("Server")
    try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)

    // Existing v1.0.0 install.
    try Data("old-exe".utf8).write(to: installed.appendingPathComponent("Headroom.exe"))
    try Data("v1.0.0\n".utf8).write(to: installed.appendingPathComponent("version.txt"))

    // Build a v1.1.0 zip payload with incompressible bytes (>20KB zipped so size sanity passes).
    var rng = SystemRandomNumberGenerator()
    let fakeExe = Data((0..<32_000).map { _ in UInt8.random(in: 0...255, using: &rng) })
    try fakeExe.write(to: payload.appendingPathComponent("Headroom.exe"))
    try Data("new-cli".utf8).write(to: payload.appendingPathComponent("headroom-cli.exe"))
    try Data("v1.1.0\n".utf8).write(to: payload.appendingPathComponent("version.txt"))

    let zipURL = server.appendingPathComponent("Headroom-windows-x64.zip")
    let sysRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
    let tar = "\(sysRoot)\\System32\\tar.exe"
    let packed = await Subprocess.run(tar, ["-a", "-c", "-f", zipURL.path, "-C", root.appendingPathComponent("Payload").path, "Headroom"], timeout: 30)
    #expect(packed != nil)

    let latestURL = server.appendingPathComponent("latest.json")
    try Data(#"{"tag_name": "v1.1.0"}"#.utf8).write(to: latestURL)

    let releases = Releases(latestURL: latestURL, assetURL: { _, _ in zipURL })
    let updater = Updater(releases: releases)

    let latest = try await updater.latest()
    #expect(latest == Version("v1.1.0"))

    // Refuses a mismatched version tag.
    await #expect(throws: UpdateError.self) {
        try await updater.install(Version("v2.0.0")!, over: installed)
    }
    #expect(try String(contentsOf: installed.appendingPathComponent("version.txt"), encoding: .utf8) == "v1.0.0\n")

    // Installs the matching v1.1.0 release and replaces the files, leaving
    // alone another update's, such as the app's during `headroom update`.
    let otherStage = installed.appendingPathComponent("\(Updater.stagePrefix)other")
    try FileManager.default.createDirectory(at: otherStage, withIntermediateDirectories: true)
    try await updater.install(Version("v1.1.0")!, over: installed)
    #expect(try String(contentsOf: installed.appendingPathComponent("version.txt"), encoding: .utf8) == "v1.1.0\n")
    #expect(try Data(contentsOf: installed.appendingPathComponent("Headroom.exe")).count == 32_000)
    #expect(FileManager.default.fileExists(atPath: installed.appendingPathComponent("headroom-cli.exe").path))
    #expect(FileManager.default.fileExists(atPath: otherStage.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: installed.path).allSatisfy { !$0.hasPrefix(Updater.oldPrefix) })
}

@Test func updaterRollsBackWhenAFileIsLocked() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-rollback-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }

    let installed = root.appendingPathComponent("Installed")
    let payload = root.appendingPathComponent("Payload/Headroom")
    let server = root.appendingPathComponent("Server")
    try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)

    // Existing v1.0.0 install with an extra DLL that we'll lock against rename.
    let lockedDLL = installed.appendingPathComponent("z_locked.dll")
    try Data("old-exe".utf8).write(to: installed.appendingPathComponent("Headroom.exe"))
    try Data("old-dll".utf8).write(to: lockedDLL)
    try Data("v1.0.0\n".utf8).write(to: installed.appendingPathComponent("version.txt"))

    var rng = SystemRandomNumberGenerator()
    let fakeExe = Data((0..<32_000).map { _ in UInt8.random(in: 0...255, using: &rng) })
    try fakeExe.write(to: payload.appendingPathComponent("Headroom.exe"))
    try Data("new-dll".utf8).write(to: payload.appendingPathComponent("z_locked.dll"))
    try Data("v1.1.0\n".utf8).write(to: payload.appendingPathComponent("version.txt"))

    let zipURL = server.appendingPathComponent("Headroom-windows-x64.zip")
    let sysRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
    let tar = "\(sysRoot)\\System32\\tar.exe"
    let packed = await Subprocess.run(tar, ["-a", "-c", "-f", zipURL.path, "-C", root.appendingPathComponent("Payload").path, "Headroom"], timeout: 30)
    #expect(packed != nil)

    // Hold z_locked.dll open without FILE_SHARE_DELETE so moving it aside fails.
    let lockHandle: HANDLE? = lockedDLL.path.replacingOccurrences(of: "/", with: "\\").withCString(encodedAs: UTF16.self) { wide in
        CreateFileW(wide, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
    }
    #expect(lockHandle != nil && lockHandle != INVALID_HANDLE_VALUE)
    defer { if let lockHandle, lockHandle != INVALID_HANDLE_VALUE { CloseHandle(lockHandle) } }

    let releases = Releases(latestURL: server.appendingPathComponent("latest.json"), assetURL: { _, _ in zipURL })
    let updater = Updater(releases: releases)

    await #expect(throws: (any Error).self) {
        try await updater.install(Version("v1.1.0")!, over: installed)
    }

    // Rollback must restore Headroom.exe and version.txt to the original v1.0.0 install.
    #expect(try String(contentsOf: installed.appendingPathComponent("Headroom.exe"), encoding: .utf8) == "old-exe")
    #expect(try String(contentsOf: installed.appendingPathComponent("version.txt"), encoding: .utf8) == "v1.0.0\n")
}

@Test func cliLinkUsesLocalAppDataEnvVarForCmdShim() throws {
    guard let localAppData = ProcessInfo.processInfo.environment["LOCALAPPDATA"], !localAppData.isEmpty else { return }
    let appDir = URL(fileURLWithPath: localAppData).appendingPathComponent("Programs/HeadroomTestShim")
    let binDir = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-shim-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: binDir) }

    let link = CLILink(appDir: appDir, binDir: binDir)
    let cmdPath = link.cmdExecutablePath(link.binary)
    #expect(cmdPath.hasPrefix("%LOCALAPPDATA%\\"))
    #expect(cmdPath.hasSuffix("\\Programs\\HeadroomTestShim\\headroom-cli.exe"))
}

@Test func registryKeepsVariablesUnexpandedAndTellsMissingApart() {
    let subkey = "Software\\HeadroomTests-\(UUID().uuidString)"
    defer { _ = subkey.withCString(encodedAs: UTF16.self) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) } }
    #expect(Registry.read(subkey, "Path").status == ERROR_FILE_NOT_FOUND)

    let path = "%USERPROFILE%\\bin;C:\\Tools é"
    #expect(Registry.setString(subkey, "Path", path, type: DWORD(REG_EXPAND_SZ)) == ERROR_SUCCESS)
    let stored = Registry.read(subkey, "Path")
    #expect(stored.string == path)
    #expect(stored.type == DWORD(REG_EXPAND_SZ))

    #expect(Registry.delete(subkey, "Path") == ERROR_SUCCESS)
    #expect(Registry.string(subkey, "Path") == nil)
}
#endif
