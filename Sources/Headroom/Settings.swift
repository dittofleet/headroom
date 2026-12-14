import AppKit
import HeadroomAccounts
import HeadroomBorrow
import HeadroomCore
import HeadroomMac
import SwiftUI

/// What the Settings window shows and changes. The preferences stay where
/// they live, and this reads them fresh and redraws the menu bar after a
/// change.
@MainActor
final class SettingsModel: ObservableObject {
    let engine: Engine
    /// Nil when this build has no CLI next to it to link.
    let commandLineTool: CLILink?
    private let onChange: () -> Void

    /// The provider waiting on a browser login.
    @Published private(set) var loggingIn: String?
    private var signIn: LoopbackSignIn?
    private var detectingDirectories = false

    init(engine: Engine, commandLineTool: CLILink?, onChange: @escaping () -> Void) {
        self.engine = engine
        self.commandLineTool = commandLineTool
        self.onChange = onChange
    }

    private func changed() {
        objectWillChange.send()
        onChange()
    }

    // MARK: Menu bar

    var showNumbers: Bool {
        get { Preferences.showNumbers }
        set { Preferences.showNumbers = newValue; changed() }
    }

    var showPace: Bool {
        get { Preferences.showPace }
        set { Preferences.showPace = newValue; changed() }
    }

    var showRemaining: Bool {
        get { Preferences.showRemaining }
        set { Preferences.showRemaining = newValue; changed() }
    }

    /// Every account in the menu, each with its own menu bar choice.
    var accounts: [MacAccount] {
        engine.providers.compactMap { $0 as? MacAccount }
    }

    /// Nil until it has numbers, since the limits differ by account.
    func menuBarChoices(_ account: MacAccount) -> [String]? {
        engine.state(account).snapshot?.choices(at: Date())
    }

    /// Without numbers, the choice as saved, or Stacked, which it defaults to.
    func menuBarChoice(_ account: MacAccount) -> Binding<String> {
        Binding {
            let saved = Preferences.menuBarLimits[account.id]
            if saved == hiddenChoice { return hiddenChoice }
            return self.engine.state(account).snapshot?.shownChoice(saved, at: Date()) ?? saved ?? stackedChoice
        } set: {
            Preferences.menuBarLimits[account.id] = $0
            self.changed()
        }
    }

    // MARK: Credentials

    func usesCLICredentials(_ service: MacService) -> Binding<Bool> {
        Binding {
            service.usesCLICredentials
        } set: { uses in
            // Its numbers go with it, so `headroom` doesn't keep printing them.
            if !uses, let account = self.accounts.first(where: { $0.id == service.id }) { self.engine.clear(account) }
            LoginPreferences.setUsesCLICredentials(service.id, uses)
            self.updateAccounts()
        }
    }

    /// For the CLI's login shown as account `id`.
    func passiveMode(_ id: String) -> Binding<Bool> {
        Binding {
            LoginPreferences.isPassive(id)
        } set: {
            LoginPreferences.setPassive(id, $0)
            self.changed()
        }
    }

    /// The service's accounts in the menu: its CLI's credentials, its logins
    /// of Headroom's own and other directories.
    func logins(_ service: MacService) -> [MacAccount] {
        accounts.filter { $0.id == service.id || service.number($0.id) != nil }
    }

    func logOut(_ account: MacAccount) {
        guard accountStore.remove(account.id) else {
            alert("Couldn't log out of \(account.name)", "The keychain refused to remove the login.")
            return
        }
        forget(account)
    }

    /// Adds a login. One at a time: starting another cancels the one waiting.
    func logIn(_ service: MacService) {
        guard let client = service.login?("").client else { return }
        cancelLogIn()
        let signIn = LoopbackSignIn.browser()
        self.signIn = signIn
        loggingIn = service.id
        Task {
            let result = await signIn.runInBrowser(client)
            // Cancelled, or replaced by another login, at any point.
            guard self.signIn === signIn else { return }
            self.signIn = nil
            loggingIn = nil
            switch result {
            case .success(let tokens):
                let id = service.newAccountID()
                guard accountStore.save(tokens, for: id) else {
                    alert("Couldn't save the \(service.name) login", "Logged in, but the keychain refused it.")
                    return
                }
                updateAccounts(new: [id])
            case .failure(let failure):
                alert("Couldn't log in to \(service.name)", failure.message)
            case nil:
                break
            }
        }
    }

    /// Adds the CLI's login in another directory, once there is one.
    func addDirectory(_ service: MacService) {
        guard let kind = service.directories else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.message = "Choose the folder \(kind.variable) points the \(service.cli) at"
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let directory = kind.init(url)
        let path = (directory.path as NSString).abbreviatingWithTildeInPath
        guard !directory.isStandard, !Preferences.directories.values.contains(directory.path) else {
            alert("\(path) is already added", directory.isStandard ? "It is where \(service.cli) credentials are." : "")
            return
        }
        Task {
            guard await directory.hasLogin() else {
                alert("No \(service.cli) login in \(path)", "Log in there with `\(kind.variable)=\(path) \(kind.login)`, then add it again.")
                return
            }
            guard let id = service.add(directory.path) else { return }
            Preferences.removedDirectories.removeAll { $0 == directory.path }
            updateAccounts(new: [id])
        }
    }

    /// Only stops reading it: the login stays the CLI's.
    func removeDirectory(id: String, path: String) {
        Preferences.directories[id] = nil
        // Back to the default, for whichever directory gets its number next.
        LoginPreferences.setPassive(id, true)
        Preferences.removedDirectories.append(path)
        Preferences.menuBarLimits[id] = nil
        // One that joined another account isn't fetched as its own.
        if let account = accounts.first(where: { $0.id == id }) { engine.clear(account) }
        updateAccounts()
    }

    /// Drops an account that is gone, with its numbers and its menu bar choice.
    private func forget(_ account: MacAccount) {
        engine.clear(account)
        Preferences.menuBarLimits[account.id] = nil
        updateAccounts()
    }

    func cancelLogIn() {
        signIn?.cancel()
        signIn = nil
        loggingIn = nil
    }

    /// Picks up CLI directories logged in to since, such as ~/.claude-work.
    func detectDirectories() {
        guard !detectingDirectories else { return }
        detectingDirectories = true
        Task {
            let added = await detectCLIDirectories()
            if !added.isEmpty { updateAccounts(new: added) }
            detectingDirectories = false
        }
    }

    /// Picks up logins that changed in place, as when `claude login` switches
    /// accounts. The engine drops the numbers of the one before.
    func syncAccounts() {
        if appAccounts() != accounts { updateAccounts() }
    }

    /// Fetches only what is new: the other accounts' numbers still stand.
    /// `new` accounts drop whatever numbers a former one with the same id left.
    private func updateAccounts(new: [String] = []) {
        engine.providers = appAccounts()
        for account in accounts where new.contains(account.id) { engine.clear(account) }
        engine.refresh()
        changed()
    }

    // MARK: General

    var startAtLogin: Bool {
        get { LoginItem.isEnabled }
        set {
            do { try LoginItem.set(enabled: newValue) } catch { LoginItem.openSystemSettings() }
            changed()
        }
    }

    func installCommandLineTool() {
        guard let commandLineTool else { return }
        let path = (commandLineTool.link.path as NSString).abbreviatingWithTildeInPath
        let replacing = commandLineTool.state == .foreign
        if replacing {
            guard alert("Replace \(path)?", "It already exists and doesn't point at this copy of Headroom.", buttons: ["Replace", "Cancel"]) == .alertFirstButtonReturn else { return }
        }
        do {
            try commandLineTool.install(replacing: replacing)
            let folder = (commandLineTool.link.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            alert("Installed the headroom command", "It is linked at \(path). If your shell can't find it, add \(folder) to your PATH.")
        } catch {
            alert("Couldn't install the command line tool", error.localizedDescription)
        }
        changed()
    }

    func uninstallCommandLineTool() {
        do { try commandLineTool?.uninstall() } catch {
            alert("Couldn't uninstall the command line tool", error.localizedDescription)
        }
        changed()
    }
}

/// A toolbar tab per page, each fitting the window to itself.
@MainActor
func settingsTabs(_ model: SettingsModel) -> NSTabViewController {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    tabs.canPropagateSelectedChildViewControllerTitle = false
    func add(_ label: String, _ image: NSImage?, _ page: some View) {
        // On the window's own background, so the sections are the only cards.
        let host = NSHostingController(rootView: Form { page }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(width: 480)
            .fixedSize())
        host.sizingOptions = .preferredContentSize
        let item = NSTabViewItem(viewController: host)
        item.label = label
        item.image = image
        tabs.addTabViewItem(item)
    }
    add("General", NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil), GeneralSettings(model: model))
    for service in appServices {
        add(service.name, service.image, ServiceSettings(model: model, service: service))
    }
    return tabs
}

private struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Toggle("Show numbers in menu bar", isOn: $model.showNumbers)
        Toggle("Show pace marker", isOn: $model.showPace)
        Toggle("Show remaining instead of used", isOn: $model.showRemaining)
        Toggle("Start at login", isOn: $model.startAtLogin)
        if let tool = model.commandLineTool {
            LabeledContent {
                switch tool.state {
                case .installed: Button("Uninstall") { model.uninstallCommandLineTool() }
                case .stale: Button("Repair") { model.installCommandLineTool() }
                case .missing, .foreign: Button("Install") { model.installCommandLineTool() }
                }
            } label: {
                Text("Command line tool")
                Text("`headroom` prints the numbers for agents and scripts")
            }
        }
    }
}

/// A section for each account in the menu, then where the logins come from.
private struct ServiceSettings: View {
    @ObservedObject var model: SettingsModel
    let service: MacService

    var body: some View {
        let logins = model.logins(service)
        // Explained once, on the first.
        let firstPassive = logins.first { !$0.directories.isEmpty }?.id
        ForEach(logins, id: \.id) { account in
            let managed = account.provider is any AccountProvider
            Section {
                LabeledContent {
                    if managed {
                        Button("Log Out") { model.logOut(account) }
                    }
                } label: {
                    Text(account.email ?? account.name)
                    if managed {
                        Text("Managed login")
                    } else if account.directories.isEmpty {
                        Text(service.cli)
                    } else {
                        Text(account.directories.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: ", "))
                    }
                }
                MenuBarChoice(model: model, account: account)
                if !account.directories.isEmpty {
                    PassiveMode(model: model, service: service, id: account.id, explained: account.id == firstPassive)
                }
            }
        }

        if service.login != nil {
            Section {
                if model.loggingIn == service.id {
                    LabeledContent {
                        Button("Cancel") { model.cancelLogIn() }
                    } label: {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Waiting for the browser login")
                        }
                    }
                } else {
                    LabeledContent {
                        Button("Log In…") { model.logIn(service) }
                    } label: {
                        Text("Add a managed login")
                        Text("Headroom's own, leaving \(service.cli) credentials alone")
                    }
                }
            }
        }
        if let kind = service.directories {
            Section("Data Directories") {
                // Off leaves the CLI's own login out and alone.
                Toggle(isOn: model.usesCLICredentials(service)) {
                    Text((kind.standard.path as NSString).abbreviatingWithTildeInPath)
                    Text("Default")
                }
                ForEach(service.addedDirectories, id: \.id) { directory in
                    LabeledContent((directory.path as NSString).abbreviatingWithTildeInPath) {
                        Button("Remove") { model.removeDirectory(id: directory.id, path: directory.path) }
                    }
                }
                LabeledContent {
                    Button("Add…") { model.addDirectory(service) }
                } label: {
                    Text("Add a directory")
                    Text("Its \(kind.variable), with its own login")
                }
            }
        }
    }
}

/// Which of the account's limits the menu bar shows, if any.
private struct MenuBarChoice: View {
    @ObservedObject var model: SettingsModel
    let account: MacAccount

    var body: some View {
        let choices = model.menuBarChoices(account)
        let choice = model.menuBarChoice(account)
        Picker("Menu bar", selection: choice) {
            ForEach(choices ?? [choice.wrappedValue == hiddenChoice ? stackedChoice : choice.wrappedValue], id: \.self) { Text($0) }
            Divider()
            Text(hiddenChoice).tag(hiddenChoice)
        }
    }
}

private struct PassiveMode: View {
    @ObservedObject var model: SettingsModel
    let service: MacService
    let id: String
    let explained: Bool

    var body: some View {
        if service.refreshesCLICredentials {
            Toggle(isOn: model.passiveMode(id)) {
                Text("Passive mode")
                if explained {
                    Text("Never refresh these credentials. While they're expired, the numbers wait for \(service.cli) to refresh them.")
                }
            }
        }
    }
}

/// A menu bar app has no window to hang this on, so it comes forward first.
@MainActor
@discardableResult
func alert(_ message: String, _ detail: String, buttons: [String] = []) -> NSApplication.ModalResponse {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = detail
    buttons.forEach { alert.addButton(withTitle: $0) }
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal()
}

/// The app has no main menu to give ⌘W to, so the window takes it itself.
final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" else {
            return super.performKeyEquivalent(with: event)
        }
        performClose(nil)
        return true
    }
}
