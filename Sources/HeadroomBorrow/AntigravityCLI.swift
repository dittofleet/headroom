import Foundation
import HeadroomCore

// Asks the Antigravity CLI itself. `agy -p /usage` answers without a model
// turn, and renews the CLI's login first when it has expired.

extension AntigravityProvider {
    /// Where the CLI's installer puts it.
    static let executable = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy")

    /// Where the CLI keeps its login without a keychain: on Linux, and on a
    /// Mac when it couldn't write the keychain item.
    static let tokenFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")

    /// Signed out, the CLI would wait for a browser sign-in instead of
    /// answering.
    static func isSignedIn() async -> Bool {
        if FileManager.default.fileExists(atPath: tokenFile.path) { return true }
        #if os(macOS)
        // Without `-w`, only whether the item is there, not its secret.
        return await Subprocess.run("/usr/bin/security", ["find-generic-password", "-s", "gemini", "-a", "antigravity"]) != nil
        #else
        return false
        #endif
    }
}

extension AntigravityProvider: Provider {
    public func fetch() async -> Result<Snapshot, FetchFailure> {
        guard FileManager.default.isExecutableFile(atPath: Self.executable.path), await Self.isSignedIn() else {
            return .failure(FetchFailure("Not signed in to the Antigravity CLI"))
        }
        // Without its log, which would otherwise gain a file every time.
        guard let output = await Subprocess.run(Self.executable.path, ["--log-file", "/dev/null", "-p", "/usage", "--output-format", "json"], timeout: 15) else {
            return .failure(FetchFailure("The Antigravity CLI couldn't get usage, run `agy` to check its login"))
        }
        guard let snapshot = Self.parse(output, now: Date()) else { return .failure(FetchFailure("Unrecognized response")) }
        return .success(snapshot)
    }
}
