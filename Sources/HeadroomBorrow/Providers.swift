import Foundation
import HeadroomCore

/// Every provider, in menu order.
public let allProviders: [any Provider] = [ClaudeCodeProvider(), CodexCLIProvider(), AntigravityProvider()]

/// Where a CLI keeps a login: its default directory, or another one an
/// environment variable points it at, each with a login of its own.
public protocol CLIDirectory: Sendable, Hashable {
    static var standard: Self { get }
    /// The environment variable that points the CLI at another directory.
    static var variable: String { get }
    /// The command that logs the CLI in.
    static var login: String { get }
    /// In the names of the directories found in the home folder.
    static var keyword: String { get }
    /// A file the CLI leaves in a directory it has run with.
    static var marker: String { get }

    /// Without a trailing slash.
    var path: String { get }
    init(_ url: URL)
    /// Who the CLI is logged in as here. `id` is the same in every
    /// directory logged in to that account.
    func account() -> (email: String?, id: String?)
    func hasLogin() async -> Bool
    /// The usage of the login here, as account `id`.
    func provider(id: String) -> any Provider
}

extension CLIDirectory {
    var url: URL { URL(fileURLWithPath: path) }
    public var isStandard: Bool { self == Self.standard }

    /// The directories in the home folder the CLI has run with, other than
    /// its default: any with the keyword in its name and the marker inside,
    /// such as ~/.claude-work.
    public static func inHome(_ home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Self] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return names.filter { $0.localizedCaseInsensitiveContains(keyword) }
            .map { Self(home.appendingPathComponent($0)) }
            .filter { !$0.isStandard && FileManager.default.fileExists(atPath: $0.url.appendingPathComponent(marker).path) }
    }
}

/// Which providers are fetched, with whose credentials, and how much Headroom
/// may do with each of Claude Code's logins.
public enum LoginPreferences {
    private static let store = PreferenceStore.shared

    public static func isEnabled(_ id: String) -> Bool {
        !disabled.contains(id)
    }

    public static func setEnabled(_ id: String, _ enabled: Bool) {
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
    }

    /// The providers left out altogether, whatever logins they have.
    private static var disabled: Set<String> {
        get { Set(store.stringArray(forKey: "disabledProviders")) }
        set { store.set(Array(newValue), forKey: "disabledProviders") }
    }

    public static func usesCLICredentials(_ id: String) -> Bool {
        !leavesCLICredentials.contains(id)
    }

    public static func setUsesCLICredentials(_ id: String, _ uses: Bool) {
        if uses { leavesCLICredentials.remove(id) } else { leavesCLICredentials.insert(id) }
    }

    /// The providers whose CLI credentials Headroom leaves alone. Under the
    /// key from when that meant using a login of its own instead.
    private static var leavesCLICredentials: Set<String> {
        get { Set(store.stringArray(forKey: "ownLogins")) }
        set { store.set(Array(newValue), forKey: "ownLogins") }
    }

    /// The CLI's login shown as account `id` is only read, never refreshed.
    /// While it is expired, the numbers wait for the CLI to refresh it.
    public static func isPassive(_ id: String) -> Bool {
        !refreshing.contains(id)
    }

    public static func setPassive(_ id: String, _ passive: Bool) {
        if passive { refreshing.remove(id) } else { refreshing.insert(id) }
    }

    /// The accounts whose CLI login Headroom refreshes.
    private static var refreshing: Set<String> {
        get { Set(store.stringArray(forKey: "refreshesCLICredentials")) }
        set { store.set(Array(newValue), forKey: "refreshesCLICredentials") }
    }
}
