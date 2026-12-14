import Foundation
import Testing
@testable import HeadroomCore
@testable import HeadroomBorrow

private let now = Date(timeIntervalSince1970: 1_789_873_000)

@Test func claudeCredentials() throws {
    let creds = try #require(ClaudeProvider.parseCredentials(Data(
        #"{"claudeAiOauth": {"accessToken": "t", "expiresAt": 1789891084074, "subscriptionType": "max"}}"#.utf8), source: .keychain(account: "me")))
    #expect(creds.plan == "Max")
    #expect(creds.expiresAt == Date(timeIntervalSince1970: 1_789_891_084.074))
    #expect(creds.refreshToken == nil && creds.scopes.isEmpty)
    #expect(ClaudeProvider.parseCredentials(Data(#"{"claudeAiOauth": {}}"#.utf8), source: .keychain(account: "me")) == nil)
}

@Test func claudeRenewedDocumentKeepsClaudeCodeShape() throws {
    let stored = Data(#"""
    {"claudeAiOauth": {"accessToken": "old", "refreshToken": "r1", "expiresAt": 1789891084074,
     "scopes": ["user:inference"], "subscriptionType": "max", "rateLimitTier": "default_claude_max_5x"},
     "somethingElse": {"kept": true}}
    """#.utf8)
    let renewal = ClaudeProvider.Renewal(token: "new", refreshToken: "r2", expiresAt: now, refreshTokenExpiresAt: now.addingTimeInterval(60), scopes: ["user:inference", "user:profile"])
    let document = try #require(ClaudeProvider.renewedDocument(stored, with: renewal))
    let root = try #require(Parse.object(document))
    let oauth = try #require(root["claudeAiOauth"] as? [String: Any])
    #expect(oauth["accessToken"] as? String == "new")
    #expect(oauth["refreshToken"] as? String == "r2")
    #expect(oauth["expiresAt"] as? Int64 == 1_789_873_000_000)
    #expect(oauth["refreshTokenExpiresAt"] as? Int64 == 1_789_873_060_000)
    #expect(oauth["scopes"] as? [String] == ["user:inference", "user:profile"])
    #expect(oauth["subscriptionType"] as? String == "max" && oauth["rateLimitTier"] as? String == "default_claude_max_5x")
    #expect((root["somethingElse"] as? [String: Any])?["kept"] as? Bool == true)

    // The renewed credentials read back like the originals did.
    let creds = try #require(ClaudeProvider.parseCredentials(document, source: .keychain(account: "me")))
    #expect(creds.token == "new" && creds.refreshToken == "r2" && creds.expiresAt == now && creds.plan == "Max")

    // Without a new refresh token, the stored one stays.
    let kept = try #require(ClaudeProvider.renewedDocument(stored, with: ClaudeProvider.Renewal(token: "n", refreshToken: nil, expiresAt: now, refreshTokenExpiresAt: nil, scopes: [])))
    #expect(ClaudeProvider.parseCredentials(kept, source: .keychain(account: "me"))?.refreshToken == "r1")
    #expect(ClaudeProvider.parseCredentials(kept, source: .keychain(account: "me"))?.scopes == ["user:inference"])
    #expect(ClaudeProvider.renewedDocument(Data("{}".utf8), with: renewal) == nil)
}

@Test func codexCredentials() throws {
    let creds = try #require(CodexProvider.parseCredentials(Data(#"{"tokens": {"access_token": "t", "account_id": "a"}}"#.utf8)))
    #expect(creds.token == "t" && creds.accountID == "a")
    #expect(CodexProvider.parseCredentials(Data(#"{"OPENAI_API_KEY": "k", "tokens": null}"#.utf8)) == nil)
}

@Test func codexDirectoryAccount() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let claims = Data(#"{"sub":"user","email":"me@example.com"}"#.utf8).base64EncodedString()
        .replacingOccurrences(of: "=", with: "")
    try Data(#"{"tokens": {"access_token": "t", "account_id": "team", "id_token": "h.\#(claims).s"}}"#.utf8)
        .write(to: directory.appendingPathComponent("auth.json"))
    let codexDir = CodexDirectory(directory)
    let account = codexDir.account()
    // Members of one team share its account id, so the user tells them apart.
    #expect(account.email == "me@example.com" && account.id == "user/team")
    #expect(CodexCLIProvider(id: "codex-1", directory: codexDir).account == "user/team")
}

@Test func claudeCodeDirectoryAccountTracksLoginChanges() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let config = directory.appendingPathComponent(".claude.json")
    let claudeDir = ClaudeCodeDirectory(directory)
    let provider = ClaudeCodeProvider(id: "claude-1", directory: claudeDir)

    try Data(#"{"oauthAccount": {"emailAddress": "a@example.com", "accountUuid": "u1", "organizationUuid": "o1"}}"#.utf8)
        .write(to: config)
    #expect(claudeDir.account().email == "a@example.com" && claudeDir.account().id == "u1/o1")
    #expect(provider.account == "u1/o1")

    // Switching logins updates both the email and account identity immediately.
    try Data(#"{"oauthAccount": {"emailAddress": "b@example.com", "accountUuid": "u2", "organizationUuid": "o2"}}"#.utf8)
        .write(to: config)
    #expect(claudeDir.account().email == "b@example.com" && claudeDir.account().id == "u2/o2")
    #expect(provider.account == "u2/o2")

    // Logging out removes the account identity.
    try Data("{}".utf8).write(to: config)
    #expect(claudeDir.account().email == nil && claudeDir.account().id == nil)
    #expect(provider.account == nil)
}

@Test func claudeKeychainWriteSwitchesToArgumentsPastSecurityLineLimit() throws {
    let small = TokenRenewer.keychainWrite(Data(repeating: 0x41, count: 1900), account: "me", service: "Claude Code-credentials")
    #expect(small.args == ["-i"])
    let line = try #require(small.input.flatMap { String(data: $0, encoding: .utf8) })
    #expect(line.utf8.count <= 4032 && line.hasPrefix("add-generic-password -U -a \"me\" -s ") && line.hasSuffix("\"\n"))

    let large = TokenRenewer.keychainWrite(Data(repeating: 0x41, count: 2000), account: "me", service: "Claude Code-credentials")
    #expect(large.input == nil)
    #expect(large.args == ["add-generic-password", "-U", "-a", "me", "-s", "Claude Code-credentials", "-X", String(repeating: "41", count: 2000)])
}

@Test func claudeCodeDirectoriesInHome() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    for path in [".claude-work/.claude.json", "Claude2/.claude.json", ".claude/.claude.json", "claude-notes/readme.md", "other/.claude.json"] {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
    }
    try Data().write(to: home.appendingPathComponent(".claude.json"))
    let found = ClaudeCodeDirectory.inHome(home).map { $0.url.lastPathComponent }.sorted()
    // Its .claude is not ~/.claude, so it counts here.
    #expect(found == [".claude", ".claude-work", "Claude2"])
}

#if os(macOS)
@Test func claudeCodeDirectoryKeychainItemsMatchClaudeCode() {
    #expect(ClaudeCodeDirectory.standard.keychainService == "Claude Code-credentials")
    // CLAUDE_CONFIG_DIR=/Users/me/.claude-work, with or without a trailing slash.
    #expect(ClaudeCodeDirectory(URL(fileURLWithPath: "/Users/me/.claude-work/")).keychainService == "Claude Code-credentials-1e91dd84")
}
#endif
