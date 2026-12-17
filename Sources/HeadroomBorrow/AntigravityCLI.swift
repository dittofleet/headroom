import Foundation
import HeadroomCore
#if os(Windows)
import WinSDK
#endif

// Asks the Antigravity CLI itself. `agy -p /usage` answers without a model
// turn, and renews the CLI's login first when it has expired.

extension AntigravityProvider {
    /// Where the CLI's installer puts it.
    static func findExecutable() -> String? {
        #if os(Windows)
        var candidates: [String] = []
        if let localAppData = ProcessInfo.processInfo.environment["LOCALAPPDATA"], !localAppData.isEmpty {
            candidates.append(URL(fileURLWithPath: localAppData).appendingPathComponent("agy/bin/agy.exe").path)
        }
        candidates.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy.exe").path)
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return path
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in pathEnv.split(separator: ";") {
            let trimmed = dir.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let candidate = URL(fileURLWithPath: trimmed).appendingPathComponent("agy.exe").path
            if FileManager.default.fileExists(atPath: candidate) { return candidate }
        }
        return nil
        #else
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        #endif
    }

    /// Where the CLI keeps its login without a keychain: on Linux, and on a
    /// Mac/Windows when it couldn't write to the credential store.
    static let tokenFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")

    /// Signed out, the CLI would wait for a browser sign-in instead of
    /// answering.
    static func isSignedIn() async -> Bool {
        if FileManager.default.fileExists(atPath: tokenFile.path) { return true }
        #if os(macOS)
        // Without `-w`, only whether the item is there, not its secret.
        return await Subprocess.run("/usr/bin/security", ["find-generic-password", "-s", "gemini", "-a", "antigravity"]) != nil
        #elseif os(Windows)
        return hasWindowsCredential("gemini:antigravity")
        #else
        return false
        #endif
    }

    #if os(Windows)
    /// Checks whether a generic Windows Credential Manager entry exists
    /// without reading or exposing its secret.
    private static func hasWindowsCredential(_ target: String) -> Bool {
        target.withCString(encodedAs: UTF16.self) { wide in
            var cred: PCREDENTIALW?
            guard CredReadW(wide, DWORD(CRED_TYPE_GENERIC), 0, &cred) else { return false }
            if let cred { CredFree(cred) }
            return true
        }
    }
    #endif
}

extension AntigravityProvider: Provider {
    public func fetch() async -> Result<Snapshot, FetchFailure> {
        guard let executable = Self.findExecutable(), await Self.isSignedIn() else {
            return .failure(FetchFailure("Not signed in to the Antigravity CLI"))
        }
        #if os(Windows)
        let nullLog = "NUL"
        #else
        let nullLog = "/dev/null"
        #endif
        // Without its log, which would otherwise gain a file every time.
        guard let output = await Subprocess.run(executable, ["--log-file", nullLog, "-p", "/usage", "--output-format", "json"], timeout: 15) else {
            return .failure(FetchFailure("The Antigravity CLI couldn't get usage, run `agy` to check its login"))
        }
        guard let snapshot = Self.parse(output, now: Date()) else { return .failure(FetchFailure("Unrecognized response")) }
        return .success(snapshot)
    }
}
