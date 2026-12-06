import AppKit
import HeadroomAccounts
import HeadroomCore
import HeadroomBorrow

/// Every provider, in menu order, and the ways Settings lets it be fetched.
let appServices: [MacService] = [
    MacService(borrowed: ClaudeCodeProvider(), cli: "Claude Code CLI", refreshesCLICredentials: true) { ClaudeAccountProvider(store: accountStore, id: $0) },
    MacService(borrowed: CodexProvider(), cli: "Codex CLI", refreshesCLICredentials: false) { CodexAccountProvider(store: accountStore, id: $0) },
    MacService(borrowed: AntigravityProvider(), cli: "Antigravity CLI", refreshesCLICredentials: false, login: nil),
]

/// Headroom's own logins, for any number of accounts of a provider.
let accountStore = AccountStore(accessGroup: nil, lockDirectory: Engine.defaultCacheFile?.deletingLastPathComponent())

/// Every account to fetch, in menu order: each provider's CLI credentials,
/// unless Settings turned them off, then its logins of Headroom's own and
/// other Claude Code directories, by number.
func appAccounts() -> [MacAccount] {
    let stored = accountStore.accounts()
    return appServices.flatMap { $0.accounts(stored: stored) }
}

/// Adds the Claude Code directories in the home folder that have a login,
/// unless they were removed in Settings. Returns the ids they were added as.
@MainActor
func detectClaudeDirectories() async -> [String] {
    guard let service = appServices.first(where: \.borrowsDirectories) else { return [] }
    var added: [String] = []
    for directory in ClaudeCodeDirectory.inHome() where !Preferences.removedDirectories.contains(directory.path) {
        if !Preferences.directories.values.contains(directory.path), await directory.hasLogin(), let id = service.add(directory) {
            added.append(id)
        }
    }
    return added
}

/// A provider, fetched with its CLI's credentials, with logins of
/// Headroom's own, with the CLI's logins in other directories, or any mix.
struct MacService {
    let borrowed: any Provider
    let cli: String
    /// Whether expired CLI credentials are refreshed, outside Passive mode.
    let refreshesCLICredentials: Bool
    /// The login stored under an id. Nil when Headroom can't log in on its own.
    let login: ((String) -> any AccountProvider)?

    var id: String { borrowed.id }
    var name: String { borrowed.name }

    var usesCLICredentials: Bool {
        login == nil || LoginPreferences.usesCLICredentials(id)
    }

    /// Whether the CLI's logins in other directories can be added, as
    /// Claude Code's for each CLAUDE_CONFIG_DIR.
    var borrowsDirectories: Bool { borrowed is ClaudeCodeProvider }

    /// The number in a login's or directory's id, as 2 in "claude-2".
    func number(_ id: String) -> Int? {
        id.hasPrefix("\(self.id)-") ? Int(id.dropFirst(self.id.count + 1)) : nil
    }

    /// Where the next login or directory goes: the lowest number no saved
    /// one has.
    func newAccountID() -> String {
        let taken = Set((accountStore.accounts().map(\.id) + Preferences.directories.keys).compactMap(number))
        return "\(id)-\((1...).first { !taken.contains($0) }!)"
    }

    /// Saves a directory under the next number, unless it is already saved,
    /// and returns that account's id.
    @MainActor
    func add(_ directory: ClaudeCodeDirectory) -> String? {
        guard !Preferences.directories.values.contains(directory.path) else { return nil }
        let id = newAccountID()
        Preferences.directories[id] = directory.path
        return id
    }

    /// The CLI's credentials first, then the logins and directories in the
    /// order they were added. Numbered in that order, as "Claude 2", once
    /// there is more than one. Directories logged in to an account already
    /// shown are left out: they would only fetch the same numbers again.
    func accounts(stored: [(id: String, email: String?)]) -> [MacAccount] {
        let standard = (borrowed as? ClaudeCodeProvider)?.directory.account()
        var all: [(provider: any Provider, email: String?, account: String?)] = usesCLICredentials ? [(borrowed, standard?.email, standard?.id)] : []
        if let login {
            var added: [(provider: any Provider, email: String?, account: String?)] = stored.filter { number($0.id) != nil }.map { (login($0.id), $0.email, nil) }
            if borrowsDirectories {
                added += Preferences.directories.filter { number($0.key) != nil }.map { id, path in
                    let provider = ClaudeCodeProvider(id: id, directory: ClaudeCodeDirectory(URL(fileURLWithPath: path)))
                    let account = provider.directory.account()
                    return (provider, account.email, account.id)
                }
            }
            all += added.sorted { number($0.provider.id)! < number($1.provider.id)! }
        }
        var shown = Set<String>()
        let accounts = all.filter { $0.account.map { shown.insert($0).inserted } ?? true }
        return accounts.enumerated().map { index, account in
            let number = accounts.count > 1 ? "\(index + 1)" : ""
            return MacAccount(provider: account.provider, name: [name, number].filter { !$0.isEmpty }.joined(separator: " "), glyph: borrowed.glyph + number, email: account.email)
        }
    }
}

/// One account in the menu.
struct MacAccount: Provider {
    let provider: any Provider
    let name: String
    let glyph: String
    /// Who it is logged in as, when known.
    let email: String?

    var id: String { provider.id }
    var usageURL: URL? { provider.usageURL }
    /// Where Claude Code keeps the login it borrows.
    var directory: ClaudeCodeDirectory? {
        (provider as? ClaudeCodeProvider)?.directory
    }

    func fetch() async -> Result<Snapshot, FetchFailure> {
        await provider.fetch()
    }
}

extension LoopbackSignIn {
    /// Long enough to log in, short enough not to keep Codex's one port
    /// from `codex login` all day.
    private static let timeout: TimeInterval = 5 * 60

    /// Logs Headroom in on its own, the way `claude login` and `codex
    /// login` do: the provider's page in the default browser.
    static func browser() -> LoopbackSignIn {
        LoopbackSignIn { result in
            let message = if case .success = result { "You can close this tab and go back to Headroom." } else { "Headroom couldn't log in. You can close this tab." }
            let page = "<!doctype html><meta charset=utf-8><meta name=color-scheme content=\"light dark\"><title>Headroom</title><body style=\"font: 15px system-ui; text-align: center; margin-top: 20vh\">\(message)"
            return "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
        }
    }

    func runInBrowser(_ client: OAuthClient) async -> Result<AccountTokens, FetchFailure>? {
        await run(client) { url in
            if !NSWorkspace.shared.open(url) {
                finish(.failure(FetchFailure("Could not open the sign-in page")))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) { [weak self] in
                MainActor.assumeIsolated { self?.finish(.failure(FetchFailure("Sign-in timed out"))) }
            }
        }
    }
}
