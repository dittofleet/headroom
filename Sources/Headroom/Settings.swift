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

    func passiveMode(_ service: MacService) -> Binding<Bool> {
        Binding {
            LoginPreferences.isPassive(service.id)
        } set: {
            LoginPreferences.setPassive(service.id, $0)
            self.changed()
        }
    }

    /// The service's logins of Headroom's own and other directories.
    func numbered(_ service: MacService) -> [MacAccount] {
        accounts.filter { service.number($0.id) != nil }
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

    /// Adds Claude Code's login in another directory, once there is one.
    func addDirectory(_ service: MacService) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.message = "Choose the folder CLAUDE_CONFIG_DIR points Claude Code at"
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let directory = ClaudeCodeDirectory(url)
        let path = (directory.path as NSString).abbreviatingWithTildeInPath
        guard directory != .standard, !Preferences.directories.values.contains(directory.path) else {
            alert("\(path) is already added", directory == .standard ? "It is where \(service.cli) credentials are." : "")
            return
        }
        Task {
            guard await directory.hasLogin() else {
                alert("No Claude Code login in \(path)", "Log in there with `CLAUDE_CONFIG_DIR=\(path) claude`, then add it again.")
                return
            }
            guard let id = service.add(directory) else { return }
            Preferences.removedDirectories.removeAll { $0 == directory.path }
            updateAccounts(new: [id])
        }
    }

    /// Only stops reading it: the login stays Claude Code's.
    func removeDirectory(_ account: MacAccount) {
        Preferences.directories[account.id] = nil
        if let directory = account.directory { Preferences.removedDirectories.append(directory.path) }
        forget(account)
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

    /// Picks up Claude Code directories logged in to since, such as
    /// ~/.claude-work.
    func detectDirectories() {
        guard !detectingDirectories else { return }
        detectingDirectories = true
        Task {
            let added = await detectClaudeDirectories()
            if !added.isEmpty { updateAccounts(new: added) }
            detectingDirectories = false
        }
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

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            // Some providers can only be borrowed from their CLI.
            ForEach(appServices.filter { $0.login != nil }, id: \.id) { service in
                Section(service.name) {
                    ServiceSettings(model: model, service: service)
                }
            }
            Section("Menu Bar") {
                ForEach(model.accounts, id: \.id) { account in
                    let choices = model.menuBarChoices(account)
                    let choice = model.menuBarChoice(account)
                    Picker(account.name, selection: choice) {
                        ForEach(choices ?? [choice.wrappedValue == hiddenChoice ? stackedChoice : choice.wrappedValue], id: \.self) { Text($0) }
                        Divider()
                        Text(hiddenChoice).tag(hiddenChoice)
                    }
                }
                Toggle("Show numbers in menu bar", isOn: $model.showNumbers)
            }
            Section("General") {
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
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize()
    }
}

private struct ServiceSettings: View {
    @ObservedObject var model: SettingsModel
    let service: MacService

    var body: some View {
        let usesCLI = model.usesCLICredentials(service)
        let numbered = model.numbered(service)
        let directories = numbered.filter { $0.directory != nil }
        Toggle("Use \(service.cli) credentials", isOn: usesCLI)
        if usesCLI.wrappedValue || !directories.isEmpty, service.refreshesCLICredentials {
            Toggle(isOn: model.passiveMode(service)) {
                Text("Passive mode")
                Text("Never refresh \(service.cli) credentials. While they're expired, the numbers wait for \(service.cli) to refresh them.")
            }
        }

        ForEach(numbered, id: \.id) { account in
            if let directory = account.directory {
                LabeledContent {
                    Button("Remove") { model.removeDirectory(account) }
                } label: {
                    Text(account.name)
                    Text((directory.path as NSString).abbreviatingWithTildeInPath)
                    if let email = account.email { HiddenEmail(email: email) }
                }
            } else {
                LabeledContent {
                    Button("Log Out") { model.logOut(account) }
                } label: {
                    Text(account.name)
                    if let email = account.email { HiddenEmail(email: email) }
                }
            }
        }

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
                Text(numbered.count == directories.count ? "Log in separately" : "Log in to another account")
                Text("Leaves \(service.cli) credentials alone")
            }
        }
        if service.borrowsDirectories {
            LabeledContent {
                Button("Add…") { model.addDirectory(service) }
            } label: {
                Text("Another Claude Code directory")
                Text("Its CLAUDE_CONFIG_DIR, with its own login")
            }
        }
    }
}

/// Who an account is logged in as, shown once clicked.
private struct HiddenEmail: View {
    let email: String
    @State private var shown = false

    var body: some View {
        Text(shown ? email : "Show email")
            .onTapGesture { shown.toggle() }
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
