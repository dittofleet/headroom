import AppKit
import HeadroomCore
import HeadroomDesktop
import HeadroomMac
import SwiftUI

/// SwiftUI adapter over the shared `DesktopSettings`, adding macOS-specific
/// login-item toggling, CLI symlink management, `NSOpenPanel`, and `NSAlert`.
@MainActor
final class SettingsModel: ObservableObject {
    let desktop: DesktopSettings
    let updates: UpdateController
    /// Nil when this build has no CLI next to it to link.
    let commandLineTool: CLILink?
    private let onChange: () -> Void

    init(engine: Engine, updates: UpdateController, commandLineTool: CLILink?, onChange: @escaping () -> Void) {
        self.desktop = DesktopSettings(engine: engine)
        self.updates = updates
        self.commandLineTool = commandLineTool
        self.onChange = onChange
        self.desktop.onChange = { [weak self] in self?.changed() }
    }

    private func changed() {
        objectWillChange.send()
        onChange()
    }

    // MARK: Menu bar

    var showNumbers: Bool {
        get { desktop.showNumbers }
        set { desktop.showNumbers = newValue }
    }

    var showPace: Bool {
        get { desktop.showPace }
        set { desktop.showPace = newValue }
    }

    var showRemaining: Bool {
        get { desktop.showRemaining }
        set { desktop.showRemaining = newValue }
    }

    /// The provider waiting on a browser login.
    var loggingIn: String? { desktop.loggingIn }

    func menuBarChoices(_ account: DesktopAccount) -> [String]? {
        desktop.menuBarChoices(for: account)
    }

    func menuBarChoice(_ account: DesktopAccount) -> Binding<String> {
        Binding {
            self.desktop.shownMenuBarChoice(for: account)
        } set: {
            self.desktop.setMenuBarChoice($0, for: account.id)
        }
    }

    // MARK: Credentials

    func isEnabled(_ service: DesktopService) -> Binding<Bool> {
        Binding {
            service.isEnabled
        } set: { enabled in
            self.desktop.setEnabled(enabled, for: service)
        }
    }

    func usesCLICredentials(_ service: DesktopService) -> Binding<Bool> {
        Binding {
            service.usesCLICredentials
        } set: { uses in
            self.desktop.setUsesCLICredentials(uses, for: service)
        }
    }

    func passiveMode(_ id: String) -> Binding<Bool> {
        Binding {
            self.desktop.isPassive(id)
        } set: {
            self.desktop.setPassive($0, for: id)
        }
    }

    func logins(_ service: DesktopService) -> [DesktopAccount] {
        desktop.logins(for: service)
    }

    func logOut(_ account: DesktopAccount) {
        desktop.logOut(account, storeFailureMessage: "The keychain refused to remove the login.") { title, detail in
            alert(title, detail)
        }
    }

    func logIn(_ service: DesktopService) {
        desktop.logIn(
            service,
            openURL: { NSWorkspace.shared.open($0) },
            saveFailureMessage: "Logged in, but the keychain refused it."
        ) { title, detail in
            alert(title, detail)
        }
    }

    func cancelLogIn() {
        desktop.cancelLogIn()
    }

    func addDirectory(_ service: DesktopService) {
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
        desktop.addDirectory(url, to: service) { title, detail in
            alert(title, detail)
        }
    }

    func removeDirectory(id: String, path: String) {
        desktop.removeDirectory(id: id, path: path)
    }

    func detectDirectories() {
        desktop.detectDirectories()
    }

    func syncAccounts() {
        desktop.syncAccounts()
    }

    // MARK: General

    var startAtLogin: Bool {
        get { LoginItem.isEnabled }
        set {
            do { try LoginItem.set(enabled: newValue) } catch { LoginItem.openSystemSettings() }
            changed()
        }
    }

    var updatesAutomatically: Bool {
        get { updates.controller.automatic }
        set { updates.controller.automatic = newValue }
    }

    func installCommandLineTool() {
        guard let commandLineTool else { return }
        let path = Preferences.abbreviateHome(commandLineTool.link.path)
        let replacing = commandLineTool.state == .foreign
        if replacing {
            guard alert("Replace \(path)?", "It already exists and doesn't point at this copy of Headroom.", buttons: ["Replace", "Cancel"]) == .alertFirstButtonReturn else { return }
        }
        do {
            try commandLineTool.install(replacing: replacing)
            let folder = Preferences.abbreviateHome(commandLineTool.link.deletingLastPathComponent().path)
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
        Section {
            LabeledContent {
                if model.updates.controller.installed != nil {
                    Button("Restart to Update") { model.updates.restart() }
                } else if model.updates.controller.canUpdate {
                    Button("Check for Updates") { model.updates.check() }
                }
            } label: {
                Text("Headroom \(appVersion)")
                if let status = model.updates.controller.status { Text(status) }
            }
            if model.updates.controller.canUpdate {
                Toggle("Update automatically", isOn: $model.updatesAutomatically)
            }
        }
    }
}

/// Whether the provider is enabled, and if so a section for each account in the
/// menu, then where the logins come from.
private struct ServiceSettings: View {
    @ObservedObject var model: SettingsModel
    let service: DesktopService

    var body: some View {
        Section {
            Toggle("Enabled", isOn: model.isEnabled(service))
        }
        if service.isEnabled { details }
    }

    @ViewBuilder private var details: some View {
        let logins = model.logins(service)
        // Explained once, on the first.
        let firstPassive = logins.first { !$0.directories.isEmpty }?.id
        ForEach(logins, id: \.id) { account in
            Section {
                LabeledContent {
                    if account.isManaged {
                        Button("Log Out") { model.logOut(account) }
                    }
                } label: {
                    Text(account.displayTitle)
                    Text(account.displaySubtitle(for: service))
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
                    Text(Preferences.abbreviateHome(kind.standard.path))
                    Text("Default")
                }
                ForEach(service.addedDirectories, id: \.id) { directory in
                    LabeledContent(Preferences.abbreviateHome(directory.path)) {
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
    let account: DesktopAccount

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
    let service: DesktopService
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
