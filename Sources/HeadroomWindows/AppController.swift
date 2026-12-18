#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomDesktop
import HeadroomWin
import WinSDK

/// Owns the Windows system tray icon (`Shell_NotifyIconW`), 60-second refresh
/// timer, power-resume listener, theme-change listener, flyout popup, and
/// Settings window.
@MainActor
final class AppController: Win32Window {
    private static let className = InstalledApp.trayWindowClass
    private static let trayCallbackMsg: UINT = UINT(WM_APP + 1)
    private static let trayIconID: UINT = 1
    private static let refreshTimerID: UINT_PTR = 1
    private static let wakeTimerID: UINT_PTR = 2

    private static let cmdOpen: UINT_PTR = 3001
    private static let cmdRefresh: UINT_PTR = 3002
    private static let cmdSettings: UINT_PTR = 3003
    private static let cmdQuit: UINT_PTR = 3004

    let engine: Engine
    let appVersion: String
    private var hwnd: HWND?
    private var taskbarCreatedMsg: UINT = 0
    private var currentIcon: HICON?
    private var lastSpec: StatusIconSpec?
    private var lastTaskbarDark: Bool?
    private var trayAdded = false

    private let flyout = FlyoutWindow()
    private let updates = UpdateController()
    private let commandLineTool: CLILink? = {
        // Not from .build, where the app is HeadroomWindows.exe: that would
        // repoint the installed command at it.
        guard InstalledApp.executableURL.lastPathComponent == "Headroom.exe" else { return nil }
        let tool = CLILink(appDir: InstalledApp.directoryURL)
        return FileManager.default.fileExists(atPath: tool.binary.path) ? tool : nil
    }()
    private lazy var settings = SettingsWindow(engine: engine, updates: updates, commandLineTool: commandLineTool) { [weak self] in self?.render() }

    init(engine: Engine, appVersion: String) {
        self.engine = engine
        self.appVersion = appVersion
        super.init()
    }

    var chrome: MenuChrome {
        MenuChrome.current(updates: updates.controller)
    }

    func start() {
        let hInstance = GetModuleHandleW(nil)
        Self.className.withCString(encodedAs: UTF16.self) { cls in
            var wc = WNDCLASSEXW()
            wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
            wc.lpfnWndProc = win32WindowProc
            wc.hInstance = hInstance
            wc.hIcon = StatusIconRenderer.loadAppIcon(small: false)
            wc.hIconSm = StatusIconRenderer.loadAppIcon(small: true)
            wc.lpszClassName = cls
            RegisterClassExW(&wc)
        }

        taskbarCreatedMsg = "TaskbarCreated".withCString(encodedAs: UTF16.self) {
            RegisterWindowMessageW($0)
        }

        hwnd = Self.className.withCString(encodedAs: UTF16.self) { cls in
            "Headroom \(appVersion)".withCString(encodedAs: UTF16.self) { title in
                CreateWindowExW(0, cls, title, 0, 0, 0, 0, 0, nil, nil, hInstance, createParam)
            }
        }
        guard let hwnd else { return }

        flyout.configure(engine: engine) { [weak self] in
            self?.chrome ?? MenuChrome()
        }
        flyout.onAction = { [weak self] action in self?.handleAction(action) }
        flyout.onOpenURL = { url in openExternalURL(url) }
        flyout.onVisibilityChanged = { [weak self] visible in
            if visible {
                self?.settings.desktop.syncAccounts()
                self?.engine.refresh(manual: true)
            }
        }

        engine.onChange = { [weak self] in
            self?.render()
            self?.settings.refreshIfVisible()
        }
        updates.onChange = { [weak self] in
            self?.render()
            self?.settings.refreshIfVisible()
        }
        commandLineTool?.repairIfStale()

        render(forceIcon: true)
        settings.desktop.detectDirectories()
        engine.refresh()
        updates.tick()

        SetTimer(hwnd, Self.refreshTimerID, 60_000, nil)
    }

    func shutdown() {
        flyout.hide()
        if let hwnd {
            KillTimer(hwnd, Self.refreshTimerID)
            KillTimer(hwnd, Self.wakeTimerID)
            if trayAdded {
                var nid = NOTIFYICONDATAW()
                nid.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
                nid.hWnd = hwnd
                nid.uID = Self.trayIconID
                Shell_NotifyIconW(DWORD(NIM_DELETE), &nid)
                trayAdded = false
            }
        }
        if let icon = currentIcon {
            DestroyIcon(icon)
            currentIcon = nil
        }
    }

    private func render(forceIcon: Bool = false) {
        let now = Date()
        let spec = StatusIconSpec.make(engine: engine, chrome: chrome, now: now)
        let taskbarDark = Theme.isTaskbarDark
        if forceIcon || spec != lastSpec || taskbarDark != lastTaskbarDark {
            lastSpec = spec
            lastTaskbarDark = taskbarDark
            updateTrayIcon(spec: spec, taskbarDark: taskbarDark)
        }
        flyout.refreshIfVisible()
    }

    private func updateTrayIcon(spec: StatusIconSpec, taskbarDark: Bool) {
        guard let hwnd else { return }
        let newIcon = StatusIconRenderer.makeTrayHICON(spec: spec, taskbarDark: taskbarDark)

        var nid = NOTIFYICONDATAW()
        nid.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        nid.hWnd = hwnd
        nid.uID = Self.trayIconID
        nid.uFlags = UINT(NIF_MESSAGE | NIF_ICON | NIF_TIP)
        nid.uCallbackMessage = Self.trayCallbackMsg
        nid.hIcon = newIcon ?? currentIcon

        let tip = spec.tooltipSummary()
        withUnsafeMutableBytes(of: &nid.szTip) { raw in
            let buf = raw.bindMemory(to: WCHAR.self)
            var idx = 0
            for unit in tip.utf16 where idx + 1 < buf.count {
                buf[idx] = unit
                idx += 1
            }
            buf[idx] = 0
        }

        let op = trayAdded ? DWORD(NIM_MODIFY) : DWORD(NIM_ADD)
        if Shell_NotifyIconW(op, &nid) {
            trayAdded = true
        }

        if let newIcon {
            if let old = currentIcon { DestroyIcon(old) }
            currentIcon = newIcon
        }
    }

    private func handleAction(_ action: FlyoutRenderer.ActionID) {
        switch action {
        case .settings:
            settings.show()
        case .restartToUpdate:
            updates.restart()
        case .quit:
            shutdown()
            PostQuitMessage(0)
        }
    }

    /// Onto an installed update, unless it would interrupt something.
    private func restartIfIdle() {
        guard updates.controller.restartsItself, !flyout.showing, !settings.isVisible, !settings.desktop.isBusy else { return }
        updates.restart()
    }

    private var lastContextMenuPoint = POINT()

    private func showContextMenu(at pt: POINT) {
        guard let hwnd, let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }
        lastContextMenuPoint = pt

        func addItem(_ id: UINT_PTR, _ title: String) {
            _ = title.withCString(encodedAs: UTF16.self) {
                AppendMenuW(menu, UINT(MF_STRING), id, $0)
            }
        }
        addItem(Self.cmdOpen, "Open Headroom")
        addItem(Self.cmdRefresh, "Refresh Now")
        AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil)
        addItem(Self.cmdSettings, "Settings…")
        addItem(Self.cmdQuit, "Quit Headroom")

        SetForegroundWindow(hwnd)
        _ = TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), pt.x, pt.y, 0, hwnd, nil)
        PostMessageW(hwnd, UINT(WM_NULL), 0, 0)
    }

    override func handleMessage(_ hwnd: HWND, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        if taskbarCreatedMsg != 0 && msg == taskbarCreatedMsg {
            trayAdded = false
            render(forceIcon: true)
            return 0
        }

        switch msg {
        case InstalledApp.showFlyoutMessage:
            var work = RECT()
            SystemParametersInfoW(UINT(SPI_GETWORKAREA), 0, &work, 0)
            let anchor = POINT(x: work.right - 24, y: work.bottom)
            flyout.show(near: anchor)
            return 0

        case Self.trayCallbackMsg:
            let event = UINT(lParam & 0xFFFF)
            if event == UINT(WM_LBUTTONUP) {
                if flyout.showing {
                    flyout.hide()
                } else if Date().timeIntervalSince(flyout.lastHiddenAt) > 0.25 {
                    var pt = POINT()
                    GetCursorPos(&pt)
                    flyout.show(near: pt)
                }
                return 0
            } else if event == UINT(WM_RBUTTONUP) || event == UINT(WM_CONTEXTMENU) {
                flyout.hide()
                var pt = POINT()
                GetCursorPos(&pt)
                showContextMenu(at: pt)
                return 0
            }

        case UINT(WM_COMMAND):
            switch UINT_PTR(wParam & 0xFFFF) {
            case Self.cmdOpen:
                flyout.show(near: lastContextMenuPoint)
                return 0
            case Self.cmdRefresh:
                engine.refresh(manual: true)
                return 0
            case Self.cmdSettings:
                settings.show()
                return 0
            case Self.cmdQuit:
                shutdown()
                PostQuitMessage(0)
                return 0
            default:
                break
            }

        case UINT(WM_TIMER):
            if wParam == Self.refreshTimerID {
                restartIfIdle()
                settings.desktop.syncAccounts()
                settings.desktop.detectDirectories()
                engine.refresh()
                updates.tick()
                render()
                return 0
            } else if wParam == Self.wakeTimerID {
                KillTimer(hwnd, Self.wakeTimerID)
                settings.desktop.syncAccounts()
                engine.refresh()
                return 0
            }

        case UINT(WM_POWERBROADCAST):
            if wParam == WPARAM(PBT_APMRESUMEAUTOMATIC) || wParam == WPARAM(PBT_APMRESUMESUSPEND) {
                // Give the network a moment to come back after wake.
                SetTimer(hwnd, Self.wakeTimerID, 8_000, nil)
                return 1
            }

        case UINT(WM_SETTINGCHANGE):
            render(forceIcon: true)
            return 0

        case UINT(WM_DESTROY):
            shutdown()
            PostQuitMessage(0)
            return 0

        default:
            break
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam)
    }
}
#endif
