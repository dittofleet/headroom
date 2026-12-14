import AppKit
import HeadroomCore
import HeadroomMac

let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine: Engine
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var menuIsOpen = false
    private var iconSpec: StatusIcon.Spec?
    /// Runs while the menu is open, so "12s ago" and the countdowns move.
    private var ageTicker: Timer?
    private let updates = UpdateController()
    private lazy var settings = SettingsModel(engine: engine, commandLineTool: commandLineTool) { [weak self] in self?.render() }
    private var settingsWindow: NSWindow?
    /// Only an installed app manages the link: a build run from a checkout
    /// would point it into .build.
    private let commandLineTool: CLILink? = {
        guard InstalledApp.url.pathExtension == "app" else { return nil }
        let tool = CLILink(app: InstalledApp.url, binDir: CLILink.userBinDir)
        return FileManager.default.fileExists(atPath: tool.binary.path) ? tool : nil
    }()

    init(engine: Engine) {
        self.engine = engine
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = menu
        menu.delegate = self
        menu.autoenablesItems = false

        engine.onChange = { [weak self] in
            self?.render()
            if self?.settingsWindow?.isVisible == true { self?.settings.objectWillChange.send() }
        }
        updates.onChange = { [weak self] in self?.render() }
        commandLineTool?.repairIfStale()

        render()
        settings.detectDirectories()
        engine.refresh()
        updates.tick()

        // One cheap tick a minute: it fetches only what is due, and keeps
        // countdowns and rolled-over windows honest in between.
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settings.syncAccounts()
                self?.settings.detectDirectories()
                self?.engine.refresh()
                self?.updates.tick()
                self?.render()
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Give the network a moment to come back after wake.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                MainActor.assumeIsolated {
                    self?.settings.syncAccounts()
                    self?.engine.refresh()
                }
            }
        }
    }

    // MARK: Rendering

    private func render() {
        let now = Date()
        // Most ticks change nothing; keep the image AppKit already rasterized.
        let spec = StatusIcon.spec(engine: engine, chrome: chrome, now: now)
        if spec != iconSpec {
            iconSpec = spec
            statusItem.button?.image = StatusIcon.image(spec)
        }
        statusItem.button?.setAccessibilityLabel(accessibilitySummary(spec))
        if menuIsOpen { buildMenu(now: now) }
    }

    /// Reads out what the icon shows, a stacked weekly limit included.
    private func accessibilitySummary(_ spec: StatusIcon.Spec) -> String {
        func percent(_ used: Double) -> String {
            Format.percent(used, remaining: spec.remaining) + (spec.remaining ? " left" : "")
        }
        return spec.rows.map { row in
            let front = [row.name, row.label, row.percent.map(percent) ?? "unknown"].compactMap { $0 }.joined(separator: " ")
            let weekly = row.weekly.map { "\($0.label) \(percent($0.percent))" }
            return [front, weekly].compactMap { $0 }.joined(separator: ", ")
        }.joined(separator: ". ")
    }

    var chrome: MenuChrome {
        MenuChrome(
            updateStatus: updates.status,
            updateDetail: updates.detail,
            updateReady: updates.installed != nil,
            canUpdate: updates.canUpdate,
            showPace: Preferences.showPace,
            showNumbers: Preferences.showNumbers,
            showRemaining: Preferences.showRemaining,
            menuBarLimits: Preferences.menuBarLimits
        )
    }

    private func buildMenu(now: Date) {
        menu.removeAllItems()
        for entry in menuEntries(engine: engine, chrome: chrome, now: now) {
            switch entry {
            case .view(let view):
                // Rows and dividers only display, so keyboard navigation
                // skips them the way it skips a system separator.
                let item = NSMenuItem()
                item.view = view
                item.isEnabled = false
                menu.addItem(item)
            case .action(let title, let selector, let key):
                let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
                item.target = self
                menu.addItem(item)
            }
        }
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        settings.syncAccounts()
        menuIsOpen = true
        buildMenu(now: Date())
        // Looking is the moment freshness matters; still bounded by the
        // engine's floor and any server cooldown.
        engine.refresh(manual: true)

        ageTicker?.invalidate()
        let ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let now = Date()
                for item in self?.menu.items ?? [] { (item.view as? Ticking)?.now = now }
            }
        }
        ticker.tolerance = 0.1
        // Common modes, or it would wait while the menu tracks the mouse.
        RunLoop.main.add(ticker, forMode: .common)
        ageTicker = ticker
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
        HeaderView.revealed = []
        ageTicker?.invalidate()
        ageTicker = nil
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let window = SettingsWindow(contentViewController: settingsTabs(settings))
            window.title = "Headroom Settings"
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.center()
            // Back from a terminal where the login may have changed.
            NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.settings.syncAccounts() }
            }
            settingsWindow = window
        }
        // It doesn't follow changes while closed.
        settings.objectWillChange.send()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func restartToUpdate() {
        updates.restart()
    }

    @objc func checkForUpdates() {
        updates.check()
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }
}

// MARK: Entry point

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.contains("--version") {
    print(appVersion)
    exit(0)
}

if let index = arguments.firstIndex(of: "--login-item") {
    // For install.sh and diagnostics: on, off, or (anything else) just report.
    do {
        switch arguments.dropFirst(index + 1).first {
        case "on": try LoginItem.set(enabled: true)
        case "off": try LoginItem.set(enabled: false)
        default: break
        }
        print(LoginItem.isEnabled ? "on" : "off")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("login item: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

if arguments.contains("--print") {
    // Diagnostic: one fetch per provider, no cache, no UI.
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        for provider in appAccounts() {
            switch await provider.fetch() {
            case .success(let snapshot):
                print("\(provider.name)\(snapshot.plan.map { " (\($0))" } ?? "")")
                let now = Date()
                for limit in snapshot.limits {
                    let countdown = Format.countdown(limit.resetsAt, now: now).map { "  \($0)" } ?? ""
                    print("  \(limit.label): \(Format.percent(limit.percent))  \(Format.reset(limit.resetsAt, now: now))\(countdown)")
                }
            case .failure(let failure):
                print("\(provider.name): \(failure.message)")
            }
        }
        done.signal()
    }
    done.wait()
    exit(0)
}

MainActor.assumeIsolated {
    let cacheFile = Engine.defaultCacheFile

    if let index = arguments.firstIndex(of: "--render"), let path = arguments.dropFirst(index + 1).first {
        // Diagnostic: draw the icon and menu rows from cached state to a PNG.
        let engine = Engine(providers: appAccounts(), cacheFile: cacheFile)
        do {
            try Render.png(engine: engine, to: URL(fileURLWithPath: path), dark: arguments.contains("--dark"), updateReady: arguments.contains("--update-ready"))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("render failed: \(error)\n".utf8))
            exit(1)
        }
    }

    // A second copy would double the request rate against a tiny quota.
    if let bundleID = Bundle.main.bundleIdentifier,
       NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).count > 1 {
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate(engine: Engine(providers: appAccounts(), cacheFile: cacheFile))
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
