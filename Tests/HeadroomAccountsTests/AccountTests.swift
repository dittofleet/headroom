import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import HeadroomAccounts
@testable import HeadroomCore

private func query(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
}

/// A JWT with these claims and no real signature, which is all the parsing looks at.
private func jwt(_ claims: [String: Any]) -> String {
    let payload = OAuthSignIn.base64URL(try! JSONSerialization.data(withJSONObject: claims))
    return "eyJhbGciOiJub25lIn0.\(payload).sig"
}

@Test func claudeAuthorizeURLMatchesClaudeCode() {
    let attempt = OAuthSignIn(client: .claude, port: 54321)
    let url = attempt.authorizeURL
    #expect(url.absoluteString.hasPrefix("https://claude.com/cai/oauth/authorize?"))
    let items = query(url)
    #expect(items["code"] == "true")
    #expect(items["client_id"] == "9d1c250a-e61b-44d9-88ed-5944d1962f5e")
    #expect(items["redirect_uri"] == "http://localhost:54321/callback")
    #expect(items["scope"]?.split(separator: " ").contains("user:profile") == true)
    #expect(items["code_challenge_method"] == "S256")
    #expect(items["state"] == attempt.state)
    // The challenge is the verifier's SHA-256, never the verifier itself.
    #expect(items["code_challenge"] != attempt.verifier)
    #expect(items["code_challenge"]?.count == 43)
}

@Test func codexAuthorizeURLMatchesTheCodexCLI() {
    let attempt = OAuthSignIn(client: .codex, port: 1455)
    let items = query(attempt.authorizeURL)
    #expect(attempt.authorizeURL.host == "auth.openai.com")
    #expect(items["client_id"] == "app_EMoamEEZ73f0CkXaXp7hrann")
    #expect(items["redirect_uri"] == "http://localhost:1455/auth/callback")
    #expect(items["scope"] == "openid profile email offline_access")
    #expect(items["codex_cli_simplified_flow"] == "true")
}

@Test func redirectYieldsTheCodeOnlyForThisAttempt() throws {
    let attempt = OAuthSignIn(client: .claude, port: 1)
    let state = attempt.state.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    #expect(attempt.code(fromRequestTarget: "/favicon.ico") == nil)
    let good = try #require(attempt.code(fromRequestTarget: "/callback?code=abc&state=\(state)"))
    #expect(try good.get() == "abc")
    // Another attempt's redirect is ignored rather than ending this one.
    #expect(attempt.code(fromRequestTarget: "/callback?code=abc&state=other") == nil)
    let denied = try #require(attempt.code(fromRequestTarget: "/callback?error=access_denied&state=\(state)"))
    #expect(throws: FetchFailure.self) { try denied.get() }
}

@Test func codexTokensComeFromTheJWTs() async throws {
    let access = jwt(["exp": 1_790_000_000])
    let id = jwt(["https://api.openai.com/auth": ["chatgpt_account_id": "acct"], "email": "me@example.com"])
    let body = try JSONSerialization.data(withJSONObject: ["access_token": access, "id_token": id, "refresh_token": "r1"])
    let tokens = try #require(OAuthClient.codex.tokens(from: body, replacing: nil, now: Date()))
    #expect(tokens.accessToken == access)
    #expect(tokens.refreshToken == "r1")
    #expect(tokens.accountID == "acct")
    #expect(tokens.email == "me@example.com")
    #expect(tokens.expiresAt == Date(timeIntervalSince1970: 1_790_000_000))

    // A renewal without a new refresh token or account keeps the old ones.
    let renewal = try JSONSerialization.data(withJSONObject: ["access_token": jwt(["exp": 1_790_100_000])])
    let renewed = try #require(OAuthClient.codex.tokens(from: renewal, replacing: tokens, now: Date()))
    #expect(renewed.refreshToken == "r1")
    #expect(renewed.accountID == "acct")
    #expect(renewed.email == "me@example.com")
    #expect(renewed.expiresAt == Date(timeIntervalSince1970: 1_790_100_000))
}

@Test func claudeTokensKeepTheAccountEmail() throws {
    let body = Data(#"{"access_token": "a1", "refresh_token": "r1", "expires_in": 3600, "scope": "user:profile", "account": {"email_address": "me@example.com"}}"#.utf8)
    let tokens = try #require(OAuthClient.claude.tokens(from: body, replacing: nil, now: Date()))
    #expect(tokens.email == "me@example.com")

    // A renewal without the account keeps the old email.
    let renewal = Data(#"{"access_token": "a2", "expires_in": 3600}"#.utf8)
    let renewed = try #require(OAuthClient.claude.tokens(from: renewal, replacing: tokens, now: Date()))
    #expect(renewed.email == "me@example.com" && renewed.refreshToken == "r1")
}

@Test func tokensRenewAMinuteEarly() {
    let tokens = AccountTokens(accessToken: "t", expiresAt: Date(timeIntervalSince1970: 1000), scopes: [])
    #expect(tokens.isLive(at: Date(timeIntervalSince1970: 900)))
    #expect(!tokens.isLive(at: Date(timeIntervalSince1970: 950)))
}

#if os(Windows)
@Test func windowsDPAPIAccountStoreRoundTrip() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-dpapi-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AccountStore(accessGroup: nil, lockDirectory: dir)
    let tokens = AccountTokens(
        accessToken: "access-123",
        refreshToken: "refresh-456",
        expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
        scopes: ["user:profile"],
        accountID: "acct-1",
        plan: "Max",
        email: "user@example.com"
    )
    #expect(!store.contains("claude-1"))
    #expect(store.save(tokens, for: "claude-1"))
    #expect(store.contains("claude-1"))
    #expect(store.email("claude-1") == "user@example.com")
    #expect(store.accounts().map(\.id) == ["claude-1"])
    #expect(store.load("claude-1") == tokens)

    var updated = tokens
    updated.accessToken = "access-789"
    #expect(store.replace(updated, for: "claude-1"))
    #expect(store.load("claude-1")?.accessToken == "access-789")

    #expect(store.remove("claude-1"))
    #expect(!store.contains("claude-1"))
    #expect(!store.replace(updated, for: "claude-1"))
}

@MainActor @Test func windowsRedirectListenerIsExclusiveAndServesRequests() async throws {
    var seenTarget: String?
    let first = RedirectListener { target in
        seenTarget = target
        return "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
    }
    defer { first.cancel() }

    let port: UInt16
    switch await first.start(on: nil) {
    case .success(let p): port = p
    case .failure(let err):
        Issue.record("Failed to start listener: \(err.message)")
        return
    }

    // A second listener attempting to bind the same port must be rejected (SO_EXCLUSIVEADDRUSE).
    let second = RedirectListener { _ in nil }
    defer { second.cancel() }
    if case .success = await second.start(on: port) {
        Issue.record("Second listener unexpectedly bound the same port \(port)")
    }

    // Send a request with a large Cookie header to verify full header drain + clean response.
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/callback?code=abc&state=xyz")!)
    request.setValue(String(repeating: "k=v; ", count: 1200), forHTTPHeaderField: "Cookie")
    let (data, response) = try await URLSession.shared.data(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 200)
    #expect(String(decoding: data, as: UTF8.self) == "ok")
    #expect(seenTarget == "/callback?code=abc&state=xyz")
}
#endif
