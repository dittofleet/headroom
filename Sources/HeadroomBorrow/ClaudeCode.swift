#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import HeadroomCore

// Claude Code's own OAuth token. Once it has expired we renew it the way
// Claude Code would, and store the result back where Claude Code keeps it,
// so the two keep sharing one session instead of logging each other out.
// In Passive mode it is only ever read.

extension ClaudeProvider {
    static let signInAdvice = "sign in again with `claude login`"

    // MARK: Credentials

    struct Credentials: Sendable {
        /// Claude Code scopes its keychain item by account name. An unscoped
        /// lookup is kept for older entries, and a renewal goes back to
        /// whichever the token came from.
        enum Source: Sendable { case keychain(account: String?), file(URL) }

        var token: String
        var refreshToken: String?
        var scopes: [String]
        var expiresAt: Date?
        var plan: String?
        /// The whole stored document and where it lives, so a renewed token
        /// goes back among everything else Claude Code keeps there.
        var document: Data
        var source: Source
        var directory: ClaudeCodeDirectory

        func isLive(at now: Date) -> Bool {
            (expiresAt ?? .distantFuture) > now
        }
    }

    static func parseCredentials(_ data: Data, source: Credentials.Source, directory: ClaudeCodeDirectory = .standard) -> Credentials? {
        guard let oauth = Parse.object(data)?["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty
        else { return nil }
        let expiresAt = Parse.number(oauth["expiresAt"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        return Credentials(
            token: token,
            refreshToken: (oauth["refreshToken"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            scopes: oauth["scopes"] as? [String] ?? [],
            expiresAt: expiresAt,
            plan: planName(oauth["subscriptionType"] as? String, tier: oauth["rateLimitTier"] as? String),
            document: data,
            source: source,
            directory: directory
        )
    }

    /// Stops at the first source with a live token, so the usual case is a
    /// single subprocess. An expired one is kept only to renew or report.
    static func credentials(in directory: ClaudeCodeDirectory) async -> Credentials? {
        let now = Date()
        var expired: Credentials?
        for source in directory.sources {
            guard let creds = await read(source, in: directory) else { continue }
            if creds.isLive(at: now) { return creds }
            expired = expired ?? creds
        }
        return expired
    }

    static func read(_ source: Credentials.Source, in directory: ClaudeCodeDirectory) async -> Credentials? {
        let data: Data?
        switch source {
        case .file(let url):
            data = try? Data(contentsOf: url)
        case .keychain(let account):
            // Through /usr/bin/security rather than the Security framework:
            // the item's ACL already trusts that binary (it is how Claude
            // Code itself reads it), while our own binary would raise a
            // password prompt again after every rebuild.
            let scope = account.map { ["-a", $0] } ?? []
            data = await Subprocess.run("/usr/bin/security", ["find-generic-password"] + scope + ["-s", directory.keychainService, "-w"])
        }
        return data.flatMap { parseCredentials($0, source: source, directory: directory) }
    }

    /// The stored document with the renewed token in place of the old one.
    /// Everything else in it is kept as is, in the same shape Claude Code
    /// writes: the keys it reads back are `accessToken`, `refreshToken`,
    /// the expiries in milliseconds, and `scopes`.
    static func renewedDocument(_ document: Data, with renewal: Renewal) -> Data? {
        guard var root = Parse.object(document), var oauth = root["claudeAiOauth"] as? [String: Any] else { return nil }
        oauth["accessToken"] = renewal.token
        if let refreshToken = renewal.refreshToken { oauth["refreshToken"] = refreshToken }
        oauth["expiresAt"] = Int64(renewal.expiresAt.timeIntervalSince1970 * 1000)
        if let refreshExpiry = renewal.refreshTokenExpiresAt {
            oauth["refreshTokenExpiresAt"] = Int64(refreshExpiry.timeIntervalSince1970 * 1000)
        }
        if !renewal.scopes.isEmpty { oauth["scopes"] = renewal.scopes }
        root["claudeAiOauth"] = oauth
        return try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

/// Where Claude Code keeps a login: ~/.claude, or a directory that
/// CLAUDE_CONFIG_DIR names, each with a login of its own.
public struct ClaudeCodeDirectory: Sendable, Hashable {
    public static let standard = ClaudeCodeDirectory(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"))

    /// Without a trailing slash, as Claude Code hashes it.
    public let path: String
    var url: URL { URL(fileURLWithPath: path) }

    public init(_ url: URL) {
        path = url.standardizedFileURL.path
    }

    var isStandard: Bool { self == .standard }

    /// Its keychain item. Claude Code tells apart the one for each
    /// CLAUDE_CONFIG_DIR by a hash of the path.
    var keychainService: String {
        #if canImport(CryptoKit)
        guard !isStandard else { return "Claude Code-credentials" }
        let hash = SHA256.hash(data: Data(path.precomposedStringWithCanonicalMapping.utf8))
        return "Claude Code-credentials-" + hash.map { String(format: "%02x", $0) }.joined().prefix(8)
        #else
        return "Claude Code-credentials"
        #endif
    }

    var sources: [ClaudeProvider.Credentials.Source] {
        let file = ClaudeProvider.Credentials.Source.file(url.appendingPathComponent(".credentials.json"))
        #if os(macOS)
        return [.keychain(account: NSUserName())] + (isStandard ? [.keychain(account: nil)] : []) + [file]
        #else
        // Claude Code uses the keychain only on a Mac.
        return [file]
        #endif
    }

    /// Claude Code takes this directory as a lock around its own refresh and
    /// treats one older than a minute as abandoned. We do the same.
    var refreshLock: URL { url.appendingPathComponent(".oauth_refresh.lock") }

    /// Who Claude Code is logged in as here, from its config file: next to
    /// ~/.claude, or inside any other directory. `id` is the account and its
    /// organization, the same in every directory logged in to them.
    public func account() -> (email: String?, id: String?) {
        let config = isStandard ? url.deletingLastPathComponent().appendingPathComponent(".claude.json") : url.appendingPathComponent(".claude.json")
        let account = (try? Data(contentsOf: config)).flatMap(Parse.object)?["oauthAccount"] as? [String: Any]
        let ids = [account?["accountUuid"], account?["organizationUuid"]].compactMap { $0 as? String }
        return (account?["emailAddress"] as? String, ids.isEmpty ? nil : ids.joined(separator: "/"))
    }

    /// The directories in the home folder Claude Code has run with, other
    /// than ~/.claude: any with "claude" in its name and Claude Code's
    /// config file inside, such as ~/.claude-work.
    public static func inHome(_ home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ClaudeCodeDirectory] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return names.filter { $0.localizedCaseInsensitiveContains("claude") }
            .map { ClaudeCodeDirectory(home.appendingPathComponent($0)) }
            .filter { $0 != .standard && FileManager.default.fileExists(atPath: $0.url.appendingPathComponent(".claude.json").path) }
    }

    /// Whether Claude Code has logged in here.
    public func hasLogin() async -> Bool {
        await ClaudeProvider.credentials(in: self) != nil
    }
}

/// Claude usage with Claude Code's login: in ~/.claude as "claude", or in
/// another directory as account `id`.
public struct ClaudeCodeProvider: Provider {
    private static let base = ClaudeProvider()
    public let id: String
    public let directory: ClaudeCodeDirectory
    public var name: String { Self.base.name }
    public var glyph: String { Self.base.glyph }
    public var usageURL: URL? { Self.base.usageURL }

    public init(id: String = ClaudeProvider().id, directory: ClaudeCodeDirectory = .standard) {
        self.id = id
        self.directory = directory
    }

    public func fetch() async -> Result<Snapshot, FetchFailure> {
        await ClaudeProvider.fetch(from: directory, id: id)
    }
}

extension ClaudeProvider {
    static func fetch(from directory: ClaudeCodeDirectory, id: String) async -> Result<Snapshot, FetchFailure> {
        guard var creds = await Self.credentials(in: directory) else {
            return .failure(FetchFailure("Not signed in to Claude Code"))
        }
        // An expired token is a guaranteed 401 that would still spend the
        // endpoint's small request quota, so it is not sent.
        var result = creds.isLive(at: Date())
            ? await Self.usage(creds)
            : .failure(FetchFailure("Token expired", status: 401))
        if case .failure(let failure) = result, failure.status == 401 {
            switch await TokenRenewer.shared.renew(creds) {
            case .success(let fresh): creds = fresh
            case .failure(let failure): return .failure(failure)
            }
            result = await Self.usage(creds)
        }
        let parsed = result.flatMap { data in
            Self.parse(data, now: Date()).map(Result.success) ?? .failure(FetchFailure("Unrecognized response"))
        }
        guard case .success(var snapshot) = parsed else { return parsed }
        snapshot.plan = await PlanLookup.shared.plan(for: id, token: creds.token, scopes: creds.scopes) ?? creds.plan
        return .success(snapshot)
    }

    private static func usage(_ creds: Credentials) async -> Result<Data, FetchFailure> {
        await HTTP.get(
            endpoint,
            headers: oauthHeaders(token: creds.token).merging(["Content-Type": "application/json"]) { $1 },
            authHint: "Token rejected, \(signInAdvice)"
        )
    }
}

/// Renews an expired Claude Code token, one at a time and never while
/// Claude Code itself is doing the same.
actor TokenRenewer {
    static let shared = TokenRenewer()

    /// Claude Code's own OAuth client: the refresh token was issued to it.
    private static let client = OAuthClient.claude

    /// Refresh tokens the server has already rejected. Asking again only
    /// gets the same answer, and it stays that way until a new sign-in.
    private var dead: Set<String> = []
    /// The access token from the last renewal, per directory.
    private var lastIssued: [ClaudeCodeDirectory: String] = [:]

    func renew(_ creds: ClaudeProvider.Credentials) async -> Result<ClaudeProvider.Credentials, FetchFailure> {
        let signedOut = FetchFailure("Session expired, \(ClaudeProvider.signInAdvice)")
        let rejected = FetchFailure("Token rejected, \(ClaudeProvider.signInAdvice)")
        let leftToClaudeCode = FetchFailure("Token expired, refreshes when Claude Code next runs")
        // Passive mode only reads, which still picks up Claude Code's own
        // renewal.
        if LoginPreferences.isPassive(ClaudeProvider().id) {
            if let current = await Self.renewedSince(creds) { return .success(current) }
            return .failure(creds.isLive(at: Date()) ? rejected : leftToClaudeCode)
        }
        guard let refreshToken = creds.refreshToken, !dead.contains(refreshToken) else {
            return .failure(signedOut)
        }
        // A live token the server rejects has been revoked, or the clock is
        // off. One renewal settles which. Renewing again for the token that
        // renewal produced would not help, and would rotate the refresh
        // token on every poll.
        if creds.isLive(at: Date()), creds.token == lastIssued[creds.directory] {
            return .failure(rejected)
        }
        // The unscoped keychain lookup is only for reading an older entry.
        // A renewal could not be written back to it as the same item.
        if case .keychain(account: nil) = creds.source {
            return .failure(leftToClaudeCode)
        }
        let lock = creds.directory.refreshLock
        guard DirectoryLock.take(lock) else {
            return .failure(FetchFailure("Token expired, Claude Code is renewing it"))
        }
        defer { DirectoryLock.release(lock) }

        if let current = await Self.renewedSince(creds) { return .success(current) }
        // Switched on while this waited. Past here the refresh token is spent,
        // and only the write keeps Claude Code signed in.
        if LoginPreferences.isPassive(ClaudeProvider().id) {
            return .failure(leftToClaudeCode)
        }

        var body: [String: Any] = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": Self.client.clientID]
        if !creds.scopes.isEmpty { body["scope"] = creds.scopes.joined(separator: " ") }
        let now = Date()
        let data: Data
        switch await HTTP.post(Self.client.tokenURL, json: body, authHint: signedOut.message) {
        case .success(let body):
            data = body
        case .failure(let failure) where OAuthClient.isSpent(failure):
            dead.insert(refreshToken)
            return .failure(signedOut)
        case .failure(let failure):
            return .failure(FetchFailure("Token renewal failed, \(failure.message.lowercased())", retryAfter: failure.retryAfter))
        }
        guard let renewal = ClaudeProvider.parseRenewal(data, now: now),
              let document = ClaudeProvider.renewedDocument(creds.document, with: renewal)
        else {
            return .failure(FetchFailure("Token renewal failed, unrecognized response"))
        }

        // From here the old token may already be revoked, so the write is
        // what keeps Claude Code signed in. Report loudly if it fails, or
        // if what reads back is not what was written.
        guard await Self.store(document, to: creds.source, in: creds.directory),
              let renewed = await ClaudeProvider.read(creds.source, in: creds.directory), renewed.token == renewal.token
        else {
            return .failure(FetchFailure("Renewed token could not be saved, \(ClaudeProvider.signInAdvice)"))
        }
        lastIssued[creds.directory] = renewed.token
        return .success(renewed)
    }

    /// Claude Code may have renewed since we read, in which case the stored
    /// token is already a different, live one.
    private static func renewedSince(_ creds: ClaudeProvider.Credentials) async -> ClaudeProvider.Credentials? {
        guard let current = await ClaudeProvider.read(creds.source, in: creds.directory), current.token != creds.token, current.isLive(at: Date()) else { return nil }
        return current
    }

    private static func store(_ document: Data, to source: ClaudeProvider.Credentials.Source, in directory: ClaudeCodeDirectory) async -> Bool {
        switch source {
        case .file(let url):
            // Owner-only from the first byte, as Claude Code writes it.
            return FileManager.default.createFile(atPath: url.path, contents: document, attributes: [.posixPermissions: 0o600])
        case .keychain(let account):
            let (args, input) = keychainWrite(document, account: account, service: directory.keychainService)
            return await Subprocess.run("/usr/bin/security", args, input: input) != nil
        }
    }

    /// The same command Claude Code runs. `-U` updates the existing item in
    /// place, keeping the access list that lets /usr/bin/security read it
    /// without a prompt. Fed over stdin so the token never shows in the
    /// process list, unless the line is too long for `security -i`, which
    /// reads it into a 4096-byte buffer. Past 4032 bytes it goes as
    /// arguments, the same cutoff Claude Code uses.
    static func keychainWrite(_ document: Data, account: String?, service: String) -> (args: [String], input: Data?) {
        let hex = document.map { String(format: "%02x", $0) }.joined()
        let line = "add-generic-password -U \(account.map { "-a \"\($0)\" " } ?? "")-s \"\(service)\" -X \"\(hex)\"\n"
        if line.utf8.count <= 4032 { return (["-i"], Data(line.utf8)) }
        return (["add-generic-password", "-U"] + (account.map { ["-a", $0] } ?? []) + ["-s", service, "-X", hex], nil)
    }
}
