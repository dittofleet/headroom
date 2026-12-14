import AppKit
import HeadroomAccounts
import HeadroomCore
import HeadroomBorrow

/// Every provider, in menu order, and the ways Settings lets it be fetched.
let appServices: [MacService] = [
    MacService(borrowed: ClaudeCodeProvider(), cli: "Claude Code CLI", directories: ClaudeCodeDirectory.self, refreshesCLICredentials: true, mark: Mark.claude) { ClaudeAccountProvider(store: accountStore, id: $0) },
    MacService(borrowed: CodexCLIProvider(), cli: "Codex CLI", directories: CodexDirectory.self, refreshesCLICredentials: false, mark: Mark.codex) { CodexAccountProvider(store: accountStore, id: $0) },
    MacService(borrowed: AntigravityProvider(), cli: "Antigravity CLI", directories: nil, refreshesCLICredentials: false, mark: Mark.antigravity, login: nil),
]

/// Headroom's own logins, for any number of accounts of a provider.
let accountStore = AccountStore(accessGroup: nil, lockDirectory: Engine.defaultCacheFile?.deletingLastPathComponent())

/// Every account to fetch, in menu order: each provider's CLI credentials,
/// unless Settings turned them off, then its logins of Headroom's own and
/// other CLI directories, by number.
func appAccounts() -> [MacAccount] {
    let stored = accountStore.accounts()
    return appServices.flatMap { $0.accounts(stored: stored) }
}

/// Adds the CLI directories in the home folder that have a login, unless
/// they were removed in Settings. Returns the ids they were added as.
@MainActor
func detectCLIDirectories() async -> [String] {
    var added: [String] = []
    for service in appServices {
        guard let kind = service.directories else { continue }
        for directory in kind.inHome() where !Preferences.removedDirectories.contains(directory.path) {
            if !Preferences.directories.values.contains(directory.path), await directory.hasLogin(), let id = service.add(directory.path) {
                added.append(id)
            }
        }
    }
    return added
}

/// A provider, fetched with its CLI's credentials, with logins of
/// Headroom's own, with the CLI's logins in other directories, or any mix.
struct MacService {
    let borrowed: any Provider
    let cli: String
    /// Where the CLI keeps its logins. Nil when it is only reached by
    /// running the CLI.
    let directories: (any CLIDirectory.Type)?
    /// Whether expired CLI credentials are refreshed, outside Passive mode.
    let refreshesCLICredentials: Bool
    /// SVG path data for its Settings tab.
    let mark: String
    /// The login stored under an id. Nil when Headroom can't log in on its own.
    let login: ((String) -> any AccountProvider)?

    var id: String { borrowed.id }
    var name: String { borrowed.name }

    var usesCLICredentials: Bool {
        login == nil || LoginPreferences.usesCLICredentials(id)
    }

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

    /// The CLI's directories added besides its default, by number.
    var addedDirectories: [(id: String, path: String)] {
        Preferences.directories.filter { number($0.key) != nil }
            .sorted { number($0.key)! < number($1.key)! }
            .map { ($0.key, $0.value) }
    }

    /// Saves a directory under the next number, unless it is already saved,
    /// and returns that account's id.
    @MainActor
    func add(_ path: String) -> String? {
        guard !Preferences.directories.values.contains(path) else { return nil }
        let id = newAccountID()
        Preferences.directories[id] = path
        return id
    }

    /// The CLI's credentials first, then the logins and directories in the
    /// order they were added. Numbered in that order, as "Claude 2", once
    /// there is more than one. Directories logged in to an account already
    /// shown only join its list: they would fetch the same numbers again.
    func accounts(stored: [(id: String, email: String?)]) -> [MacAccount] {
        typealias Entry = (provider: any Provider, email: String?, account: String?, directories: [String])
        var all: [Entry] = []
        if usesCLICredentials {
            let standard = directories?.standard
            let identity = standard?.account()
            all.append((borrowed, identity?.email, identity?.id, standard.map { [$0.path] } ?? []))
        }
        if let login {
            var added: [Entry] = stored.filter { number($0.id) != nil }.map { (login($0.id), $0.email, nil, []) }
            if let directories {
                added += addedDirectories.map { id, path in
                    let directory = directories.init(URL(fileURLWithPath: path))
                    let account = directory.account()
                    return (directory.provider(id: id), account.email, account.id, [path])
                }
            }
            all += added.sorted { number($0.provider.id)! < number($1.provider.id)! }
        }
        var accounts: [Entry] = []
        for entry in all {
            if let account = entry.account, let index = accounts.firstIndex(where: { $0.account == account }) {
                accounts[index].directories += entry.directories
            } else {
                accounts.append(entry)
            }
        }
        return accounts.enumerated().map { index, account in
            let number = accounts.count > 1 ? "\(index + 1)" : ""
            return MacAccount(provider: account.provider, name: [name, number].filter { !$0.isEmpty }.joined(separator: " "), glyph: borrowed.glyph + number, email: account.email, account: account.account, directories: account.directories)
        }
    }
}

/// One account in the menu.
struct MacAccount: Provider, Equatable {
    let provider: any Provider
    let name: String
    let glyph: String
    /// Who it is logged in as, when known.
    let email: String?
    /// Same across every CLI directory logged in to this account.
    let account: String?
    /// The CLI directories logged in to it. Only the first is read.
    let directories: [String]

    var id: String { provider.id }
    var usageURL: URL? { provider.usageURL }

    static func == (a: Self, b: Self) -> Bool {
        (a.id, a.name, a.glyph, a.email, a.account, a.directories) == (b.id, b.name, b.glyph, b.email, b.account, b.directories)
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
