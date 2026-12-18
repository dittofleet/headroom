#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomDesktop
import HeadroomWin
import WinSDK

/// Native dark/light-themed Settings window rendered via `SettingsRenderer` and
/// backed by the shared `DesktopSettings` model.
@MainActor
final class SettingsWindow: Win32Window {
    private static let className = "HeadroomSettingsWindow"
    private static var registered = false

    let desktop: DesktopSettings
    private let updates: UpdateController
    private let commandLineTool: CLILink?
    private let onChange: () -> Void
    private var hwnd: HWND?
    private var selectedTab: Int = 0
    private var scale: Float = 1.0
    private var scrollY: Float = 0
    private var theme: Theme = .currentApp
    private var layout: SettingsRenderer.Layout?
    private var hoveredAction: SettingsRenderer.Action?
    private var trackingMouse = false

    /// State for the native dropdown popup menu when choosing a tray limit.
    private var activePickerAccountID: String?
    private var activePickerOptions: [String] = []
    private static let pickerCommandBase: UINT_PTR = 5000

    init(engine: Engine, updates: UpdateController, commandLineTool: CLILink?, onChange: @escaping () -> Void) {
        self.desktop = DesktopSettings(engine: engine)
        self.updates = updates
        self.commandLineTool = commandLineTool
        self.onChange = onChange
        super.init()
        self.desktop.onChange = { [weak self] in
            self?.onChange()
            self?.refreshIfVisible()
        }
    }

    var isVisible: Bool {
        guard let hwnd else { return false }
        return IsWindowVisible(hwnd)
    }

    var currentState: SettingsRenderer.State {
        SettingsRenderer.State(
            selectedTab: selectedTab,
            showPace: desktop.showPace,
            showRemaining: desktop.showRemaining,
            startAtLogin: LoginItem.isEnabled,
            cliToolState: commandLineTool?.state,
            updateStatus: updates.controller.status,
            updateReady: updates.controller.installed != nil,
            canUpdate: updates.controller.canUpdate,
            updatesAutomatically: updates.controller.automatic,
            loggingInServiceID: desktop.loggingIn
        )
    }

    func show() {
        ensureWindow()
        guard let hwnd else { return }
        desktop.syncAccounts()
        theme = Theme.currentApp
        applyDwmTheme(hwnd: hwnd, dark: theme.isDark)
        rebuildLayout(recenter: !isVisible)
        ShowWindow(hwnd, SW_SHOW)
        SetForegroundWindow(hwnd)
        InvalidateRect(hwnd, nil, false)
    }

    func refreshIfVisible() {
        guard let hwnd, isVisible else { return }
        theme = Theme.currentApp
        applyDwmTheme(hwnd: hwnd, dark: theme.isDark)
        rebuildLayout()
        InvalidateRect(hwnd, nil, false)
    }

    private func ensureWindow() {
        guard hwnd == nil else { return }
        let hInstance = GetModuleHandleW(nil)
        if !Self.registered {
            Self.className.withCString(encodedAs: UTF16.self) { cls in
                var wc = WNDCLASSEXW()
                wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
                wc.style = UINT(CS_HREDRAW | CS_VREDRAW)
                wc.lpfnWndProc = win32WindowProc
                wc.hInstance = hInstance
                wc.hIcon = StatusIconRenderer.loadAppIcon(small: false)
                wc.hIconSm = StatusIconRenderer.loadAppIcon(small: true)
                wc.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512)) // IDC_ARROW
                wc.lpszClassName = cls
                RegisterClassExW(&wc)
            }
            Self.registered = true
        }

        let style = DWORD(WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU)
        hwnd = Self.className.withCString(encodedAs: UTF16.self) { cls in
            "Headroom Settings".withCString(encodedAs: UTF16.self) { title in
                CreateWindowExW(0, cls, title, style, CW_USEDEFAULT, CW_USEDEFAULT, 480, 320, nil, nil, hInstance, createParam)
            }
        }
        if let hwnd {
            applyDwmTheme(hwnd: hwnd, dark: Theme.currentApp.isDark)
        }
    }

    private func applyDwmTheme(hwnd: HWND, dark: Bool) {
        // DWMWA_USE_IMMERSIVE_DARK_MODE = 20
        var darkVal: Int32 = dark ? 1 : 0
        _ = DwmSetWindowAttribute(hwnd, 20, &darkVal, DWORD(MemoryLayout<Int32>.size))
    }

    private func rebuildLayout(recenter: Bool = false, dpiOverride: UINT? = nil) {
        guard let hwnd else { return }
        let rawDpi = dpiOverride ?? GetDpiForWindow(hwnd)
        let dpi: UINT = rawDpi > 0 ? rawDpi : 96
        scale = Float(dpi) / 96.0

        // Cap client height to the monitor's work area (minus window chrome and
        // breathing room) so high-DPI displays can always scroll to the bottom.
        let style = DWORD(GetWindowLongW(hwnd, GWL_STYLE))
        let exStyle = DWORD(GetWindowLongW(hwnd, GWL_EXSTYLE))
        var chrome = RECT(left: 0, top: 0, right: 0, bottom: 0)
        AdjustWindowRectExForDpi(&chrome, style, false, exStyle, dpi)
        let chromeH = (chrome.bottom - chrome.top)

        var mi = MONITORINFO()
        mi.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        GetMonitorInfoW(MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTONEAREST)), &mi)
        let work = mi.rcWork
        let workH = work.bottom - work.top
        let maxClientLogicalH = max(220, Float(workH - chromeH - Int32(ceil(48 * scale))) / scale)

        let measure = Canvas(width: 16, height: 16, clearText: false)
        let built = SettingsRenderer.buildLayout(
            settings: desktop,
            state: currentState,
            now: Date(),
            maxWindowHeight: maxClientLogicalH,
            measureCanvas: measure
        )
        layout = built

        let maxScroll = max(0, built.contentHeight - built.windowHeight)
        scrollY = max(0, min(scrollY, maxScroll))

        var rect = RECT(
            left: 0,
            top: 0,
            right: Int32(ceil(built.width * scale)),
            bottom: Int32(ceil(built.windowHeight * scale))
        )
        AdjustWindowRectExForDpi(&rect, style, false, exStyle, dpi)
        let winW = rect.right - rect.left
        let winH = rect.bottom - rect.top

        if recenter {
            let x = work.left + (work.right - work.left - winW) / 2
            let y = work.top + max(16, (workH - winH) / 2)
            SetWindowPos(hwnd, nil, x, y, winW, winH, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
        } else {
            SetWindowPos(hwnd, nil, 0, 0, winW, winH, UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
        }
    }

    private func hitTest(x: Float, y: Float) -> SettingsRenderer.Action? {
        guard let layout else { return nil }
        for region in layout.regions {
            if region.inToolbar {
                if region.rect.contains(x: x, y: y) { return region.action }
            } else if y >= SettingsRenderer.toolbarHeight {
                if region.rect.contains(x: x, y: y + scrollY) { return region.action }
            }
        }
        return nil
    }

    private func rectForAction(_ action: SettingsRenderer.Action) -> RectF? {
        guard let layout else { return nil }
        return layout.regions.first { $0.action == action }?.rect
    }

    private func perform(_ action: SettingsRenderer.Action) {
        switch action {
        case .selectTab(let idx):
            if idx != selectedTab {
                selectedTab = idx
                scrollY = 0
                hoveredAction = nil
                rebuildLayout()
                if let hwnd { InvalidateRect(hwnd, nil, false) }
            }

        case .togglePace:
            desktop.showPace.toggle()

        case .toggleRemaining:
            desktop.showRemaining.toggle()

        case .toggleStartAtLogin:
            let next = !LoginItem.isEnabled
            do {
                try LoginItem.set(enabled: next)
            } catch {
                showAlert(title: "Start at login", message: error.localizedDescription)
            }
            onChange()
            refreshIfVisible()

        case .installCLITool:
            installCommandLineTool()

        case .uninstallCLITool:
            uninstallCommandLineTool()

        case .checkUpdates:
            updates.check()

        case .toggleAutomaticUpdates:
            updates.controller.automatic.toggle()

        case .restartToUpdate:
            updates.restart()

        case .toggleEnabled(let serviceID):
            guard let service = appServices.first(where: { $0.id == serviceID }) else { return }
            desktop.setEnabled(!service.isEnabled, for: service)

        case .toggleUsesCLI(let serviceID):
            guard let service = appServices.first(where: { $0.id == serviceID }) else { return }
            desktop.setUsesCLICredentials(!service.usesCLICredentials, for: service)

        case .togglePassive(let id):
            desktop.setPassive(!desktop.isPassive(id), for: id)

        case .openTrayPicker(let accountID, let options, let current):
            showTrayPickerMenu(accountID: accountID, options: options, current: current, action: action)

        case .logOut(let accountID):
            guard let account = desktop.accounts.first(where: { $0.id == accountID }) else { return }
            desktop.logOut(account, storeFailureMessage: "Could not remove the saved login.") { [weak self] title, msg in
                self?.showAlert(title: title, message: msg)
            }

        case .logIn(let serviceID):
            guard let service = appServices.first(where: { $0.id == serviceID }) else { return }
            desktop.logIn(
                service,
                openURL: { openExternalURL($0) },
                saveFailureMessage: "Windows DPAPI refused to save the login."
            ) { [weak self] title, msg in
                self?.showAlert(title: title, message: msg)
            }

        case .cancelLogIn:
            desktop.cancelLogIn()

        case .addDirectory(let serviceID):
            guard let service = appServices.first(where: { $0.id == serviceID }),
                  let kind = service.directories else { return }
            guard let chosen = pickFolder(owner: hwnd, title: "Choose the folder \(kind.variable) points \(service.cli) at") else { return }
            desktop.addDirectory(URL(fileURLWithPath: chosen), to: service) { [weak self] title, msg in
                self?.showAlert(title: title, message: msg)
            }

        case .removeDirectory(let id, let path):
            desktop.removeDirectory(id: id, path: path)
        }
    }

    private func showTrayPickerMenu(accountID: String, options: [String], current: String, action: SettingsRenderer.Action) {
        guard let hwnd, let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }

        activePickerAccountID = accountID
        activePickerOptions = options

        for (idx, option) in options.enumerated() {
            if option == hiddenChoice && idx > 0 {
                AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil)
            }
            let flags = UINT(MF_STRING) | (option == current ? UINT(MF_CHECKED) : 0)
            _ = option.withCString(encodedAs: UTF16.self) {
                AppendMenuW(menu, flags, Self.pickerCommandBase + UINT_PTR(idx), $0)
            }
        }

        var pt = POINT()
        if let rect = rectForAction(action) {
            pt = POINT(x: Int32(rect.x * scale), y: Int32((rect.y + rect.h - scrollY) * scale))
            ClientToScreen(hwnd, &pt)
        } else {
            GetCursorPos(&pt)
        }

        _ = TrackPopupMenu(menu, UINT(TPM_LEFTALIGN | TPM_TOPALIGN), pt.x, pt.y, 0, hwnd, nil)
    }

    private func installCommandLineTool() {
        guard let tool = commandLineTool else { return }
        let path = Preferences.abbreviateHome(tool.cmdShim.path)
        let replacing = tool.state == .foreign
        if replacing {
            guard confirm(title: "Replace \(path)?", message: "It already exists and doesn't point at this copy of Headroom.") else { return }
        }
        do {
            try tool.install(replacing: replacing)
            let folder = Preferences.abbreviateHome(tool.binDir.path)
            showAlert(title: "Installed the headroom command", message: "Installed at \(path). \(folder) has been added to your PATH (restart open terminals to pick it up).")
        } catch {
            showAlert(title: "Couldn't install the command line tool", message: error.localizedDescription)
        }
        onChange()
        refreshIfVisible()
    }

    private func uninstallCommandLineTool() {
        do {
            try commandLineTool?.uninstall()
        } catch {
            showAlert(title: "Couldn't uninstall the command line tool", message: error.localizedDescription)
        }
        onChange()
        refreshIfVisible()
    }

    private func confirm(title: String, message: String) -> Bool {
        message.withCString(encodedAs: UTF16.self) { msg in
            title.withCString(encodedAs: UTF16.self) { cap in
                MessageBoxW(hwnd, msg, cap, UINT(MB_YESNO | MB_ICONQUESTION)) == IDYES
            }
        }
    }

    /// Off the main thread, whose queue would otherwise wait for the alert to
    /// be dismissed, and fetches with it.
    private func showAlert(title: String, message: String) {
        let owner = UInt(bitPattern: hwnd)
        Thread.detachNewThread {
            message.withCString(encodedAs: UTF16.self) { msg in
                title.withCString(encodedAs: UTF16.self) { cap in
                    _ = MessageBoxW(HWND(bitPattern: owner), msg, cap, UINT(MB_OK | MB_ICONINFORMATION))
                }
            }
        }
    }

    private func pickFolder(owner: HWND?, title: String) -> String? {
        var displayName = [WCHAR](repeating: 0, count: Int(MAX_PATH))
        var resultPath: String?
        title.withCString(encodedAs: UTF16.self) { titlePtr in
            displayName.withUnsafeMutableBufferPointer { nameBuf in
                var bi = BROWSEINFOW()
                bi.hwndOwner = owner
                bi.pszDisplayName = nameBuf.baseAddress
                bi.lpszTitle = titlePtr
                bi.ulFlags = UINT(BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE)
                if let pidl = SHBrowseForFolderW(&bi) {
                    defer { CoTaskMemFree(pidl) }
                    var pathBuf = [WCHAR](repeating: 0, count: Int(MAX_PATH))
                    if SHGetPathFromIDListW(pidl, &pathBuf) {
                        resultPath = String(decodingCString: pathBuf, as: UTF16.self)
                    }
                }
            }
        }
        return resultPath
    }

    override func handleMessage(_ hwnd: HWND, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        switch msg {
        case UINT(WM_CLOSE):
            ShowWindow(hwnd, SW_HIDE)
            return 0

        case UINT(WM_ACTIVATE):
            if (wParam & 0xFFFF) != UINT(WA_INACTIVE) {
                desktop.syncAccounts()
            }
            return 0

        case UINT(WM_DPICHANGED):
            let newDpi = UINT(wParam & 0xFFFF)
            if let suggested = UnsafePointer<RECT>(bitPattern: Int(lParam)) {
                SetWindowPos(
                    hwnd, nil,
                    suggested.pointee.left, suggested.pointee.top,
                    suggested.pointee.right - suggested.pointee.left,
                    suggested.pointee.bottom - suggested.pointee.top,
                    UINT(SWP_NOZORDER | SWP_NOACTIVATE)
                )
            }
            rebuildLayout(dpiOverride: newDpi)
            InvalidateRect(hwnd, nil, false)
            return 0

        case UINT(WM_SETTINGCHANGE):
            refreshIfVisible()
            return 0

        case UINT(WM_ERASEBKGND):
            return 1

        case UINT(WM_PAINT):
            paint(hwnd)
            return 0

        case UINT(WM_KEYDOWN):
            if wParam == WPARAM(VK_ESCAPE) || (wParam == WPARAM(0x57) && (GetKeyState(VK_CONTROL) & Int16(bitPattern: 0x8000)) != 0) {
                ShowWindow(hwnd, SW_HIDE)
                return 0
            }

        case UINT(WM_MOUSEWHEEL):
            if let layout {
                let delta = Int16(truncatingIfNeeded: (wParam >> 16) & 0xFFFF)
                let maxScroll = max(0, layout.contentHeight - layout.windowHeight)
                if maxScroll > 0 {
                    scrollY = max(0, min(maxScroll, scrollY - Float(delta) * 0.35))
                    InvalidateRect(hwnd, nil, false)
                }
            }
            return 0

        case UINT(WM_MOUSEMOVE):
            if !trackingMouse {
                var tme = TRACKMOUSEEVENT()
                tme.cbSize = DWORD(MemoryLayout<TRACKMOUSEEVENT>.size)
                tme.dwFlags = DWORD(TME_LEAVE)
                tme.hwndTrack = hwnd
                TrackMouseEvent(&tme)
                trackingMouse = true
            }
            let px = Float(Int16(truncatingIfNeeded: lParam & 0xFFFF)) / scale
            let py = Float(Int16(truncatingIfNeeded: (lParam >> 16) & 0xFFFF)) / scale
            let hit = hitTest(x: px, y: py)
            if hit != hoveredAction {
                hoveredAction = hit
                InvalidateRect(hwnd, nil, false)
            }
            return 0

        case UINT(WM_MOUSELEAVE):
            trackingMouse = false
            if hoveredAction != nil {
                hoveredAction = nil
                InvalidateRect(hwnd, nil, false)
            }
            return 0

        case UINT(WM_SETCURSOR):
            if (lParam & 0xFFFF) == LPARAM(HTCLIENT) {
                let id: Int = hoveredAction != nil ? 32649 : 32512 // IDC_HAND : IDC_ARROW
                SetCursor(LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: id)))
                return 1
            }

        case UINT(WM_LBUTTONUP):
            let px = Float(Int16(truncatingIfNeeded: lParam & 0xFFFF)) / scale
            let py = Float(Int16(truncatingIfNeeded: (lParam >> 16) & 0xFFFF)) / scale
            if let action = hitTest(x: px, y: py) {
                perform(action)
            }
            return 0

        case UINT(WM_COMMAND):
            let cmd = UINT_PTR(wParam & 0xFFFF)
            if cmd >= Self.pickerCommandBase,
               let accountID = activePickerAccountID {
                let idx = Int(cmd - Self.pickerCommandBase)
                if idx >= 0, idx < activePickerOptions.count {
                    let choice = activePickerOptions[idx]
                    activePickerAccountID = nil
                    activePickerOptions = []
                    desktop.setMenuBarChoice(choice, for: accountID)
                    return 0
                }
            }

        default:
            break
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam)
    }

    private func paint(_ hwnd: HWND) {
        paint(hwnd, background: theme.windowBg, clearText: false) { canvas, _, _ in
            guard let layout else { return }
            SettingsRenderer.draw(
                layout: layout,
                selectedTab: selectedTab,
                on: canvas,
                scale: scale,
                scrollY: scrollY,
                theme: theme,
                hoveredAction: hoveredAction
            )
        }
    }
}

@discardableResult
func openExternalURL(_ url: URL) -> Bool {
    "open".withCString(encodedAs: UTF16.self) { verb in
        url.absoluteString.withCString(encodedAs: UTF16.self) { target in
            Int(bitPattern: ShellExecuteW(nil, verb, target, nil, nil, SW_SHOWNORMAL)) > 32
        }
    }
}
#endif
