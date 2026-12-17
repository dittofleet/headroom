#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomDesktop
import WinSDK

/// Borderless top-most Windows 11 flyout window anchored above the system
/// tray. Draws directly via `FlyoutRenderer` (the exact same renderer used by
/// `--render`), supports live 1-second ticking, hover highlights, click-to-reveal
/// emails, external usage links, and click-outside / Escape dismissal.
@MainActor
final class FlyoutWindow: Win32Window {
    private static let className = "HeadroomFlyoutWindow"
    private static var registered = false
    private static let tickTimerID: UINT_PTR = 101

    private var hwnd: HWND?
    private var isVisible = false
    private var layout: FlyoutRenderer.Layout?
    private var hoveredTarget: FlyoutRenderer.HitTarget?
    private var revealedEmails: Set<String> = []
    private var trackingMouse = false
    private var scale: Float = 1.0
    private var scrollY: Float = 0
    private var visibleHeight: Float = 0
    private var theme: Theme = .currentApp

    var onAction: ((FlyoutRenderer.ActionID) -> Void)?
    var onOpenURL: ((URL) -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?

    private weak var engine: Engine?
    private var chromeProvider: (() -> MenuChrome)?
    private var appVersion: String = "dev"

    /// Prevents immediately reopening when clicking the tray icon while closing.
    private(set) var lastHiddenAt: Date = .distantPast

    func configure(engine: Engine, appVersion: String, chrome: @escaping () -> MenuChrome) {
        self.engine = engine
        self.appVersion = appVersion
        self.chromeProvider = chrome
    }

    var showing: Bool { isVisible }

    func show(near anchor: POINT) {
        ensureWindow()
        guard let hwnd else { return }

        theme = Theme.currentApp
        applyDwmStyle(hwnd: hwnd, dark: theme.isDark)
        revealedEmails = []
        hoveredTarget = nil
        scrollY = 0
        recomputeLayout(anchor: anchor)

        ShowWindow(hwnd, SW_SHOW)
        SetForegroundWindow(hwnd)
        InvalidateRect(hwnd, nil, false)
        isVisible = true
        SetTimer(hwnd, Self.tickTimerID, 1000, nil)
        onVisibilityChanged?(true)
    }

    func hide() {
        guard let hwnd, isVisible else { return }
        KillTimer(hwnd, Self.tickTimerID)
        ShowWindow(hwnd, SW_HIDE)
        isVisible = false
        hoveredTarget = nil
        revealedEmails = []
        trackingMouse = false
        lastHiddenAt = Date()
        onVisibilityChanged?(false)
    }

    func refreshIfVisible() {
        guard let hwnd, isVisible else { return }
        theme = Theme.currentApp
        applyDwmStyle(hwnd: hwnd, dark: theme.isDark)
        var rect = RECT()
        GetWindowRect(hwnd, &rect)
        let anchor = POINT(x: rect.right, y: rect.bottom)
        recomputeLayout(anchor: anchor, preserveBottomRight: true)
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
                wc.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512)) // IDC_ARROW
                wc.lpszClassName = cls
                RegisterClassExW(&wc)
            }
            Self.registered = true
        }

        let style = DWORD(WS_POPUP)
        let exStyle = DWORD(WS_EX_TOOLWINDOW | WS_EX_TOPMOST)
        hwnd = Self.className.withCString(encodedAs: UTF16.self) { cls in
            "Headroom".withCString(encodedAs: UTF16.self) { title in
                CreateWindowExW(exStyle, cls, title, style, 0, 0, 276, 200, nil, nil, hInstance, createParam)
            }
        }
    }

    private func applyDwmStyle(hwnd: HWND, dark: Bool) {
        // DWMWA_USE_IMMERSIVE_DARK_MODE = 20, DWMWA_WINDOW_CORNER_PREFERENCE = 33 (DWMWCP_ROUND = 2)
        var darkVal: Int32 = dark ? 1 : 0
        _ = DwmSetWindowAttribute(hwnd, 20, &darkVal, DWORD(MemoryLayout<Int32>.size))
        var cornerPref: Int32 = 2
        _ = DwmSetWindowAttribute(hwnd, 33, &cornerPref, DWORD(MemoryLayout<Int32>.size))
    }

    private func recomputeLayout(anchor: POINT, preserveBottomRight: Bool = false) {
        guard let hwnd, let engine, let chromeProvider else { return }

        let monitor = MonitorFromPoint(anchor, DWORD(MONITOR_DEFAULTTONEAREST))
        var mi = MONITORINFO()
        mi.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        GetMonitorInfoW(monitor, &mi)
        let work = mi.rcWork

        let dpi = GetDpiForWindow(hwnd)
        scale = Float(dpi > 0 ? dpi : 96) / 96.0

        let measure = Canvas(width: 16, height: 16)
        let built = FlyoutRenderer.buildLayout(
            engine: engine,
            chrome: chromeProvider(),
            appVersion: appVersion,
            now: Date(),
            measureCanvas: measure
        )
        layout = built

        let pxW = Int32(ceil(built.width * scale))
        let margin = Int32(ceil(8 * scale))
        let maxPxH = max(120, (work.bottom - work.top) - margin * 2)
        let desiredPxH = Int32(ceil(built.height * scale))
        let pxH = min(desiredPxH, maxPxH)
        visibleHeight = Float(pxH) / scale
        let maxScroll = max(0, built.height - visibleHeight)
        scrollY = max(0, min(scrollY, maxScroll))

        var x: Int32
        var y: Int32
        if preserveBottomRight {
            x = anchor.x - pxW
            y = anchor.y - pxH
        } else {
            x = anchor.x - pxW / 2
            y = work.bottom - pxH - margin
        }

        // Clamp inside the monitor's work area (never overlaps taskbar).
        if x + pxW > work.right - margin { x = work.right - pxW - margin }
        if x < work.left + margin { x = work.left + margin }
        if y + pxH > work.bottom - margin { y = work.bottom - pxH - margin }
        if y < work.top + margin { y = work.top + margin }

        SetWindowPos(hwnd, HWND(bitPattern: -1), x, y, pxW, pxH, UINT(SWP_NOACTIVATE))
    }

    override func handleMessage(_ hwnd: HWND, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        switch msg {
        case UINT(WM_PAINT):
            paint(hwnd)
            return 0

        case UINT(WM_ERASEBKGND):
            return 1

        case UINT(WM_TIMER):
            if wParam == Self.tickTimerID {
                refreshIfVisible()
            }
            return 0

        case UINT(WM_ACTIVATE):
            if (wParam & 0xFFFF) == UINT(WA_INACTIVE) {
                hide()
            }
            return 0

        case UINT(WM_KEYDOWN):
            if wParam == WPARAM(VK_ESCAPE) {
                hide()
                return 0
            }

        case UINT(WM_MOUSEWHEEL):
            if let layout {
                let delta = Int16(truncatingIfNeeded: (wParam >> 16) & 0xFFFF)
                let maxScroll = max(0, layout.height - visibleHeight)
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
            if hit != hoveredTarget {
                hoveredTarget = hit
                InvalidateRect(hwnd, nil, false)
            }
            return 0

        case UINT(WM_MOUSELEAVE):
            trackingMouse = false
            if hoveredTarget != nil {
                hoveredTarget = nil
                InvalidateRect(hwnd, nil, false)
            }
            return 0

        case UINT(WM_LBUTTONUP):
            let px = Float(Int16(truncatingIfNeeded: lParam & 0xFFFF)) / scale
            let py = Float(Int16(truncatingIfNeeded: (lParam >> 16) & 0xFFFF)) / scale
            if let hit = hitTest(x: px, y: py) {
                switch hit {
                case .action(let id):
                    hide()
                    onAction?(id)
                case .openURL(let url):
                    hide()
                    onOpenURL?(url)
                case .toggleEmail(let accountID):
                    if revealedEmails.remove(accountID) == nil {
                        revealedEmails.insert(accountID)
                    }
                    InvalidateRect(hwnd, nil, false)
                }
            }
            return 0

        default:
            break
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam)
    }

    private func hitTest(x: Float, y: Float) -> FlyoutRenderer.HitTarget? {
        guard let layout else { return nil }
        for region in layout.regions where region.rect.contains(x: x, y: y + scrollY) {
            return region.target
        }
        return nil
    }

    private func paint(_ hwnd: HWND) {
        paint(hwnd, background: theme.background) { canvas, w, h in
            if let layout {
                FlyoutRenderer.draw(
                    layout: layout,
                    on: canvas,
                    offsetY: -scrollY,
                    scale: scale,
                    theme: theme,
                    revealedEmails: revealedEmails,
                    hoveredTarget: hoveredTarget,
                    now: Date()
                )
            }
            // Subtle 1px inner border
            canvas.strokeRoundedRect(x: 0.5, y: 0.5, w: Float(w) - 1, h: Float(h) - 1, radius: 8 * scale, width: 1, color: theme.border)
        }
    }
}
#endif
