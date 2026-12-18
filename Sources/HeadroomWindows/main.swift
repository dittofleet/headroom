#if os(Windows)
import Foundation
import HeadroomBorrow
import HeadroomCore
import HeadroomDesktop
import HeadroomWin
import WinSDK

let appVersion = windowsAppVersion

/// Enables Per-Monitor DPI Awareness v2 so GDI+ text and bars render crisply
/// on 100%-250% displays.
private func enableDPIAwareness() {
    if let user32 = "user32.dll".withCString(encodedAs: UTF16.self, { GetModuleHandleW($0) }),
       let sym = GetProcAddress(user32, "SetProcessDpiAwarenessContext") {
        typealias FnSetDpi = @convention(c) (UnsafeMutableRawPointer?) -> WindowsBool
        let fn = unsafeBitCast(sym, to: FnSetDpi.self)
        // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 == (HANDLE)-4
        _ = fn(UnsafeMutableRawPointer(bitPattern: -4))
    }
}

private func writeStderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

/// Sample engine for `--demo`.
@MainActor
private func makeDemoEngine(now: Date) -> Engine {
    func account(_ provider: any Provider, email: String?, directory: String? = nil) -> DesktopAccount {
        DesktopAccount(provider: provider, name: provider.name, glyph: provider.glyph, email: email, directories: directory.map { [$0] } ?? [])
    }
    func limit(_ kind: Limit.Kind, _ label: String, _ percent: Double, hours: Double) -> Limit {
        Limit(kind: kind, label: label, percent: percent, resetsAt: now.addingTimeInterval(hours * 3600), windowSeconds: kind == .session ? 5 * 3600 : 7 * 86400)
    }
    let claude = account(ClaudeCodeProvider(), email: "harper@example.com", directory: ClaudeCodeDirectory.standard.path)
    let codex = account(CodexCLIProvider(), email: "harper@example.com", directory: CodexDirectory.standard.path)
    let antigravity = account(AntigravityProvider(), email: nil)
    let engine = Engine(providers: [claude, codex, antigravity], cacheFile: nil)
    let fetchedAt = now.addingTimeInterval(-12)
    engine.apply(.success(Snapshot(limits: [
        limit(.session, "Session", 53, hours: 1.6),
        limit(.weekly, "Weekly", 50, hours: 126),
        limit(.scopedWeekly, "Fable Weekly", 64, hours: 126),
    ], plan: "Max", fetchedAt: fetchedAt)), to: claude, now: now)
    engine.apply(.success(Snapshot(limits: [
        limit(.session, "Session", 0, hours: 1.9),
        limit(.weekly, "Weekly", 40, hours: 14.5),
    ], plan: "Plus", fetchedAt: fetchedAt)), to: codex, now: now)
    engine.apply(.success(Snapshot(limits: [
        limit(.session, "Gemini Session", 12, hours: 3.2),
        limit(.weekly, "Gemini Weekly", 81, hours: 60),
    ], plan: nil, fetchedAt: fetchedAt)), to: antigravity, now: now)
    return engine
}

enableDPIAwareness()
_ = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.contains("--version") {
    print(appVersion)
    exit(0)
}

if let index = arguments.firstIndex(of: "--login-item") {
    do {
        switch arguments.dropFirst(index + 1).first {
        case "on": try LoginItem.set(enabled: true)
        case "off": try LoginItem.set(enabled: false)
        default: break
        }
        print(LoginItem.isEnabled ? "on" : "off")
        exit(0)
    } catch {
        writeStderr("login item: \(error.localizedDescription)")
        exit(1)
    }
}

if arguments.contains("--print") {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await printAccountUsage()
        done.signal()
    }
    done.wait()
    exit(0)
}

MainActor.assumeIsolated {
    let cacheFile = Engine.defaultCacheFile

    if let index = arguments.firstIndex(of: "--render-settings"), let path = arguments.dropFirst(index + 1).first {
        let now = Date()
        let demo = arguments.contains("--demo")
        let dark = arguments.contains("--dark") || (!arguments.contains("--light") && Theme.currentApp.isDark)
        let tabName = arguments.firstIndex(of: "--tab").flatMap { arguments.dropFirst($0 + 1).first }?.lowercased() ?? "general"
        let tabIndex: Int = switch tabName {
        case "claude": 1
        case "codex": 2
        case "antigravity": 3
        default: 0
        }
        let engine = demo ? makeDemoEngine(now: now) : Engine(providers: appAccounts(), cacheFile: cacheFile)
        let state = SettingsRenderer.State(
            selectedTab: tabIndex,
            showPace: Preferences.showPace,
            showRemaining: Preferences.showRemaining,
            startAtLogin: LoginItem.isEnabled,
            cliToolState: demo ? .missing : nil,
            updateStatus: arguments.contains("--update-ready") ? "v0.0.2 is ready" : nil,
            updateReady: arguments.contains("--update-ready"),
            canUpdate: demo,
            updatesAutomatically: true,
            loggingInServiceID: nil
        )
        let ok = SettingsRenderer.renderPNG(engine: engine, state: state, to: path, dark: dark, now: now)
        if !ok {
            writeStderr("render-settings failed: could not write PNG to \(path)")
            exit(1)
        }
        exit(0)
    }

    if let index = arguments.firstIndex(of: "--render"), let path = arguments.dropFirst(index + 1).first {
        let now = Date()
        let demo = arguments.contains("--demo")
        let dark = arguments.contains("--dark") || (!arguments.contains("--light") && Theme.currentApp.isDark)
        let engine = demo ? makeDemoEngine(now: now) : Engine(providers: appAccounts(), cacheFile: cacheFile)
        let chrome = MenuChrome(
            updateReady: arguments.contains("--update-ready"),
            showPace: Preferences.showPace,
            showNumbers: Preferences.showNumbers,
            showRemaining: Preferences.showRemaining,
            menuBarLimits: Preferences.menuBarLimits
        )
        let ok = FlyoutRenderer.renderPNG(engine: engine, chrome: chrome, to: path, dark: dark, now: now)
        if !ok {
            writeStderr("render failed: could not write PNG to \(path)")
            exit(1)
        }
        exit(0)
    }

    // Single-instance check: a second copy pops open the running app's flyout
    // instead of silently exiting (Windows 11 often hides tray icons in overflow).
    let mutex: HANDLE? = InstalledApp.singleInstanceMutex.withCString(encodedAs: UTF16.self) {
        CreateMutexW(nil, true, $0)
    }
    if GetLastError() == DWORD(ERROR_ALREADY_EXISTS) {
        if let mutex { CloseHandle(mutex) }
        if let existing = InstalledApp.trayWindowClass.withCString(encodedAs: UTF16.self, { FindWindowW($0, nil) }) {
            var pid: DWORD = 0
            GetWindowThreadProcessId(existing, &pid)
            if pid != 0 { _ = AllowSetForegroundWindow(pid) }
            PostMessageW(existing, InstalledApp.showFlyoutMessage, 0, 0)
        }
        exit(0)
    }

    let engine = Engine(providers: appAccounts(), cacheFile: cacheFile)
    let controller = AppController(engine: engine, appVersion: appVersion)
    controller.start()

    // Event-driven Win32 + libdispatch main loop (zero idle polling):
    // Touch DispatchQueue.main once so libdispatch initializes its main-queue
    // auto-reset Event handle, then wait in MsgWaitForMultipleObjects until
    // either a Win32 message arrives OR @MainActor / DispatchQueue.main work
    // signals the event.
    DispatchQueue.main.async {}
    typealias FnGetMainHandle = @convention(c) () -> HANDLE?
    typealias FnDrainMainQueue = @convention(c) (UnsafeMutableRawPointer?) -> Void
    let dispatchMod = "dispatch.dll".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) }
    let dispatchHandle: HANDLE? = dispatchMod
        .flatMap { GetProcAddress($0, "_dispatch_get_main_queue_handle_4CF") }
        .flatMap { unsafeBitCast($0, to: FnGetMainHandle.self)() }
    let drainMainQueue: FnDrainMainQueue? = dispatchMod
        .flatMap { GetProcAddress($0, "_dispatch_main_queue_callback_4CF") }
        .map { unsafeBitCast($0, to: FnDrainMainQueue.self) }
    let waitHandles: [HANDLE?] = dispatchHandle.map { [$0] } ?? []

    var msg = MSG()
    var running = true
    while running {
        while PeekMessageW(&msg, nil, 0, 0, UINT(PM_REMOVE)) {
            if msg.message == UINT(WM_QUIT) {
                running = false
                break
            }
            TranslateMessage(&msg)
            DispatchMessageW(&msg)
        }
        if !running { break }

        if let drainMainQueue {
            drainMainQueue(nil)
        }
        _ = RunLoop.main.run(mode: .default, before: .distantPast)

        if !waitHandles.isEmpty {
            let result = waitHandles.withUnsafeBufferPointer { buf in
                MsgWaitForMultipleObjectsEx(DWORD(buf.count), buf.baseAddress, INFINITE, DWORD(QS_ALLINPUT), DWORD(MWMO_INPUTAVAILABLE))
            }
            if result == WAIT_FAILED {
                _ = MsgWaitForMultipleObjectsEx(0, nil, 100, DWORD(QS_ALLINPUT), DWORD(MWMO_INPUTAVAILABLE))
            }
        } else {
            _ = MsgWaitForMultipleObjectsEx(0, nil, 100, DWORD(QS_ALLINPUT), DWORD(MWMO_INPUTAVAILABLE))
        }
    }

    withExtendedLifetime((controller, mutex)) {
        controller.shutdown()
        if let mutex { CloseHandle(mutex) }
    }
}
#endif
