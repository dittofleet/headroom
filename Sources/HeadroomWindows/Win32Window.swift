#if os(Windows)
import Foundation
import WinSDK

/// A window whose messages arrive at `handleMessage`. Register its class
/// with `win32WindowProc` and pass `createParam` to `CreateWindowExW`.
@MainActor
class Win32Window {
    var createParam: UnsafeMutableRawPointer {
        Unmanaged<Win32Window>.passUnretained(self).toOpaque()
    }

    func handleMessage(_ hwnd: HWND, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        DefWindowProcW(hwnd, msg, wParam, lParam)
    }

    /// Answers WM_PAINT by drawing on an off-screen canvas of the client
    /// area's size, so nothing flickers.
    func paint(_ hwnd: HWND, background: ColorARGB, clearText: Bool = true, draw: (Canvas, Int32, Int32) -> Void) {
        var ps = PAINTSTRUCT()
        guard let hdc = BeginPaint(hwnd, &ps) else { return }
        defer { EndPaint(hwnd, &ps) }

        var rect = RECT()
        GetClientRect(hwnd, &rect)
        let w = max(1, rect.right - rect.left)
        let h = max(1, rect.bottom - rect.top)

        let canvas = Canvas(width: w, height: h, clearText: clearText)
        canvas.clear(background)
        draw(canvas, w, h)

        if let hbmp = canvas.makeHBITMAP(background: background),
           let memDC = CreateCompatibleDC(hdc) {
            let old = SelectObject(memDC, hbmp)
            BitBlt(hdc, 0, 0, w, h, memDC, 0, 0, DWORD(SRCCOPY))
            SelectObject(memDC, old)
            DeleteDC(memDC)
            DeleteObject(hbmp)
        }
    }
}

func win32WindowProc(_ hwnd: HWND?, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
    guard let hwnd else { return 0 }
    if msg == UINT(WM_NCCREATE) {
        if let cs = UnsafePointer<CREATESTRUCTW>(bitPattern: Int(lParam)),
           let param = cs.pointee.lpCreateParams {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, LONG_PTR(Int(bitPattern: param)))
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam)
    }
    guard let ptr = UnsafeMutableRawPointer(bitPattern: Int(GetWindowLongPtrW(hwnd, GWLP_USERDATA))) else {
        return DefWindowProcW(hwnd, msg, wParam, lParam)
    }
    let window = Unmanaged<Win32Window>.fromOpaque(ptr).takeUnretainedValue()
    return MainActor.assumeIsolated {
        window.handleMessage(hwnd, msg, wParam, lParam)
    }
}
#endif
