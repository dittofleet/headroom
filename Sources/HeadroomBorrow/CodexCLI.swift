import Foundation
import HeadroomCore

// The Codex CLI's own token from auth.json, read-only for the same reason as
// Claude Code's.

extension CodexProvider {
    static func parseCredentials(_ data: Data) -> (token: String, accountID: String?)? {
        guard let tokens = Parse.object(data)?["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty
        else { return nil }
        return (token, tokens["account_id"] as? String)
    }
}

/// Where the Codex CLI keeps a login: ~/.codex, or a directory that
/// CODEX_HOME names, each with a login of its own.
public struct CodexDirectory: CLIDirectory {
    /// Where Codex itself would look, run from here.
    public static let standard = CodexDirectory(ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"))
    public static let variable = "CODEX_HOME"
    public static let login = "codex login"
    public static let keyword = "codex"
    public static let marker = "auth.json"

    public let path: String

    public init(_ url: URL) {
        path = url.standardizedFileURL.path
    }

    var authFile: URL { url.appendingPathComponent(Self.marker) }

    /// From the ID token next to the access token: the email, and the user
    /// with their ChatGPT account, since a team's members share the latter.
    public func account() -> (email: String?, id: String?) {
        let tokens = (try? Data(contentsOf: authFile)).flatMap(Parse.object)?["tokens"] as? [String: Any]
        let claims = (tokens?["id_token"] as? String).flatMap(Parse.jwtClaims)
        let ids = [claims?["sub"], tokens?["account_id"]].compactMap { $0 as? String }
        return (claims?["email"] as? String, ids.isEmpty ? nil : ids.joined(separator: "/"))
    }

    public func hasLogin() async -> Bool {
        (try? Data(contentsOf: authFile)).flatMap(CodexProvider.parseCredentials) != nil
    }

    public func provider(id: String) -> any Provider {
        CodexCLIProvider(id: id, directory: self)
    }
}

/// Codex usage with the Codex CLI's login: in ~/.codex as "codex", or in
/// another directory as account `id`.
public struct CodexCLIProvider: Provider {
    private static let base = CodexProvider()
    public let id: String
    let directory: CodexDirectory
    public var name: String { Self.base.name }
    public var glyph: String { Self.base.glyph }
    public var usageURL: URL? { Self.base.usageURL }
    public var account: String? { directory.account().id }

    public init(id: String = CodexProvider().id, directory: CodexDirectory = .standard) {
        self.id = id
        self.directory = directory
    }

    public func fetch() async -> Result<Snapshot, FetchFailure> {
        guard let data = try? Data(contentsOf: directory.authFile), let creds = CodexProvider.parseCredentials(data) else {
            return .failure(FetchFailure("Not signed in to Codex"))
        }
        let result = await HTTP.get(CodexProvider.endpoint, headers: CodexProvider.headers(token: creds.token, accountID: creds.accountID), authHint: "Login expired, refreshes when Codex next runs")
        return result.flatMap { data in
            CodexProvider.parse(data, now: Date()).map { .success($0) } ?? .failure(FetchFailure("Unrecognized response"))
        }
    }
}
