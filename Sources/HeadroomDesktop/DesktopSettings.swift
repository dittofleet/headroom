import Foundation
import HeadroomAccounts
import HeadroomBorrow
import HeadroomCore

/// Shared Settings state and account management for desktop apps (macOS and
/// Windows). Owns preference mutations, multi-account refreshing, CLI directory
/// discovery/addition/removal, and browser OAuth sign-in lifecycle while
/// letting each platform supply its own UI, file picker, and alerts.
@MainActor
public final class DesktopSettings {
    public let engine: Engine
    public var onChange: () -> Void

    /// The service id currently waiting on a browser login, if any.
    public private(set) var loggingIn: String?
    private var signIn: LoopbackSignIn?
    private var detectingDirectories = false

    /// Whether quitting now could lose a login: one in the browser, or one a
    /// fetch is renewing.
    public var isBusy: Bool {
        loggingIn != nil || engine.providers.contains(where: engine.isFetching)
    }

    public init(engine: Engine, onChange: @escaping () -> Void = {}) {
        self.engine = engine
        self.onChange = onChange
    }

    // MARK: Preferences

    public var showNumbers: Bool {
        get { Preferences.showNumbers }
        set { Preferences.showNumbers = newValue; onChange() }
    }

    public var showPace: Bool {
        get { Preferences.showPace }
        set { Preferences.showPace = newValue; onChange() }
    }

    public var showRemaining: Bool {
        get { Preferences.showRemaining }
        set { Preferences.showRemaining = newValue; onChange() }
    }

    // MARK: Accounts & status-icon limit choices

    /// Every account currently in the menu.
    public var accounts: [DesktopAccount] {
        engine.providers.compactMap { $0 as? DesktopAccount }
    }

    /// Accounts belonging to `service`: its CLI credentials, Headroom-managed
    /// logins, and extra CLI directories.
    public func logins(for service: DesktopService) -> [DesktopAccount] {
        accounts.filter { $0.id == service.id || service.number($0.id) != nil }
    }

    /// Nil until the account has numbers, since limits differ per account.
    public func menuBarChoices(for account: DesktopAccount, at now: Date = Date()) -> [String]? {
        engine.state(account).snapshot?.choices(at: now)
    }

    /// Currently active status-icon choice for `account`, falling back to
    /// saved or `stackedChoice` when no snapshot exists yet.
    public func shownMenuBarChoice(for account: DesktopAccount, at now: Date = Date()) -> String {
        let saved = Preferences.menuBarLimits[account.id]
        if saved == hiddenChoice { return hiddenChoice }
        return engine.state(account).snapshot?.shownChoice(saved, at: now) ?? saved ?? stackedChoice
    }

    public func setMenuBarChoice(_ choice: String, for accountID: String) {
        var limits = Preferences.menuBarLimits
        limits[accountID] = choice
        Preferences.menuBarLimits = limits
        onChange()
    }

    // MARK: Credentials & directories

    /// A disabled provider is neither shown nor fetched. Its logins and
    /// directories are kept for when it is enabled again.
    public func setEnabled(_ enabled: Bool, for service: DesktopService) {
        if loggingIn == service.id { cancelLogIn() }
        for account in logins(for: service) { engine.clear(account) }
        LoginPreferences.setEnabled(service.id, enabled)
        updateAccounts()
    }

    public func setUsesCLICredentials(_ uses: Bool, for service: DesktopService) {
        // Its numbers go with it, so `headroom` doesn't keep printing them.
        if !uses, let account = accounts.first(where: { $0.id == service.id }) {
            engine.clear(account)
        }
        LoginPreferences.setUsesCLICredentials(service.id, uses)
        updateAccounts()
    }

    public func isPassive(_ id: String) -> Bool {
        LoginPreferences.isPassive(id)
    }

    public func setPassive(_ passive: Bool, for id: String) {
        LoginPreferences.setPassive(id, passive)
        onChange()
    }

    public func logOut(
        _ account: DesktopAccount,
        storeFailureMessage: String,
        onAlert: (String, String) -> Void
    ) {
        guard accountStore.remove(account.id) else {
            onAlert("Couldn't log out of \(account.name)", storeFailureMessage)
            return
        }
        engine.clear(account)
        var limits = Preferences.menuBarLimits
        limits[account.id] = nil
        Preferences.menuBarLimits = limits
        updateAccounts()
    }

    /// Starts a browser OAuth login for `service`. Only one runs at a time:
    /// starting another cancels the one waiting.
    public func logIn(
        _ service: DesktopService,
        openURL: @escaping @MainActor (URL) -> Bool,
        saveFailureMessage: String,
        onAlert: @escaping @MainActor (String, String) -> Void
    ) {
        guard let client = service.login?("").client else { return }
        cancelLogIn()
        let signIn = LoopbackSignIn.browser()
        self.signIn = signIn
        loggingIn = service.id
        onChange()

        Task {
            let result = await signIn.runInBrowser(client, open: openURL)
            // Cancelled, or replaced by another login, at any point.
            guard self.signIn === signIn else { return }
            self.signIn = nil
            loggingIn = nil
            switch result {
            case .success(let tokens):
                let id = service.newAccountID()
                guard accountStore.save(tokens, for: id) else {
                    onChange()
                    onAlert("Couldn't save the \(service.name) login", saveFailureMessage)
                    return
                }
                updateAccounts(new: [id])
            case .failure(let failure):
                onChange()
                onAlert("Couldn't log in to \(service.name)", failure.message)
            case nil:
                onChange()
            }
        }
    }

    public func cancelLogIn() {
        let had = signIn != nil || loggingIn != nil
        signIn?.cancel()
        signIn = nil
        loggingIn = nil
        if had { onChange() }
    }

    /// Validates and adds a CLI directory chosen by the user.
    public func addDirectory(
        _ url: URL,
        to service: DesktopService,
        onAlert: @escaping @MainActor (String, String) -> Void
    ) {
        guard let kind = service.directories else { return }
        let directory = kind.init(url)
        let display = Preferences.abbreviateHome(directory.path)
        guard !directory.isStandard, !Preferences.directories.values.contains(directory.path) else {
            onAlert("\(display) is already added", directory.isStandard ? "It is where \(service.cli) credentials are." : "")
            return
        }
        Task {
            guard await directory.hasLogin() else {
                #if os(Windows)
                // In full: PowerShell doesn't expand "~" in an assignment.
                let command = "$env:\(kind.variable)=\"\(directory.path)\"; \(kind.login)"
                #else
                let command = "\(kind.variable)=\(display) \(kind.login)"
                #endif
                onAlert(
                    "No \(service.cli) login in \(display)",
                    "Log in there with `\(command)`, then add it again."
                )
                return
            }
            guard let id = service.add(directory.path) else { return }
            var removed = Preferences.removedDirectories
            removed.removeAll { $0 == directory.path }
            Preferences.removedDirectories = removed
            updateAccounts(new: [id])
        }
    }

    /// Only stops reading the directory: the login stays the CLI's.
    public func removeDirectory(id: String, path: String) {
        var dirs = Preferences.directories
        dirs[id] = nil
        Preferences.directories = dirs
        // Back to the default, for whichever directory gets its number next.
        LoginPreferences.setPassive(id, true)
        var removed = Preferences.removedDirectories
        removed.append(path)
        Preferences.removedDirectories = removed
        var limits = Preferences.menuBarLimits
        limits[id] = nil
        Preferences.menuBarLimits = limits
        // One that joined another account isn't fetched as its own.
        if let account = accounts.first(where: { $0.id == id }) {
            engine.clear(account)
        }
        updateAccounts()
    }

    /// Picks up CLI directories logged in to since, such as `~/.claude-work`.
    public func detectDirectories() {
        guard !detectingDirectories else { return }
        detectingDirectories = true
        Task {
            let added = await detectCLIDirectories()
            if !added.isEmpty { updateAccounts(new: added) }
            detectingDirectories = false
        }
    }

    /// Picks up logins that changed in place, as when `claude login` switches
    /// accounts. The engine drops stale numbers of the one before.
    public func syncAccounts() {
        if appAccounts() != accounts { updateAccounts() }
    }

    /// Fetches only what is new: existing accounts' numbers still stand.
    /// `new` accounts drop whatever numbers a former one with the same id left.
    public func updateAccounts(new: [String] = []) {
        engine.providers = appAccounts()
        for account in accounts where new.contains(account.id) {
            engine.clear(account)
        }
        engine.refresh()
        onChange()
    }
}
