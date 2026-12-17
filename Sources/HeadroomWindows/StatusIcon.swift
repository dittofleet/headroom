#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomDesktop
import WinSDK

/// Renders `StatusIconSpec` as a native Windows system tray `HICON` (live
/// stacked usage bars that adapt to the taskbar's light/dark theme) and as a
/// preview strip for `--render`.
enum StatusIconRenderer {
    static func drawBar(
        on canvas: Canvas,
        x: Float,
        y: Float,
        w: Float,
        h: Float,
        percent: Double?,
        remaining: Bool,
        trackColor: ColorARGB,
        fillColor: ColorARGB,
        minFill: Float? = nil,
        dotted: Bool = false
    ) {
        let radius = h / 2
        canvas.fillRoundedRect(x: x, y: y, w: w, h: h, radius: radius, color: trackColor)
        let shown = Float(Format.fill(percent, remaining: remaining))
        guard shown > 0 else { return }
        let fillW = min(w, max(w * shown / 100.0, minFill ?? h))
        if dotted {
            let step = max(2.0, h * 1.15)
            let dashW = max(1.2, h * 0.75)
            var cx = x
            while cx < x + fillW {
                let dw = min(dashW, x + fillW - cx)
                canvas.fillRoundedRect(x: cx, y: y, w: dw, h: h, radius: radius, color: fillColor)
                cx += step
            }
        } else {
            canvas.fillRoundedRect(x: x, y: y, w: fillW, h: h, radius: radius, color: fillColor)
        }
    }

    /// Renders the live square system tray icon (typically 16x16 at 100% DPI,
    /// 32x32 at 200% DPI) showing one horizontal bar per visible account.
    static func makeTrayCanvas(spec: StatusIconSpec, size: Int32, taskbarDark: Bool) -> Canvas {
        let canvas = Canvas(width: size, height: size, clearText: false)
        canvas.clear(ColorARGB(0x000000, alpha: 0))

        let s = Float(size)
        let scale = s / 16.0
        let plain = taskbarDark ? ColorARGB(0xFFFFFF) : ColorARGB(0x18181B)
        let theme = taskbarDark ? Theme.dark : Theme.light

        func ink(_ level: Level) -> ColorARGB {
            switch level {
            case .normal: return plain
            case .warning: return theme.warning.blended(fraction: 0.35, with: plain)
            case .critical: return theme.critical.blended(fraction: 0.25, with: plain)
            }
        }

        let rows = Array(spec.rows.prefix(3))
        if rows.isEmpty {
            // Neutral headroom bars when no accounts are configured.
            let pad = 2.0 * scale
            let bw = s - pad * 2
            let bh = 3.0 * scale
            canvas.fillRoundedRect(x: pad, y: 4.0 * scale, w: bw, h: bh, radius: bh / 2, color: plain.withAlpha(0.5))
            canvas.fillRoundedRect(x: pad, y: 9.0 * scale, w: bw, h: bh, radius: bh / 2, color: plain.withAlpha(0.5))
            return canvas
        }

        let padX = 1.0 * scale
        let barW = s - padX * 2
        let count = rows.count
        let barH: Float = count == 1 ? 6.0 * scale : (count == 2 ? 4.5 * scale : 3.2 * scale)
        let gapY: Float = count == 1 ? 0 : (count == 2 ? 2.5 * scale : 1.6 * scale)
        let totalH = Float(count) * barH + Float(max(0, count - 1)) * gapY
        let startY = (s - totalH) / 2.0

        for (index, row) in rows.enumerated() {
            let y = startY + Float(index) * (barH + gapY)
            let alpha: Float = (row.stale || row.percent == nil) ? 0.45 : 1.0
            let color = ink(Level(percent: row.percent ?? 0))

            if let weekly = row.weekly {
                let topH = max(1.5 * scale, barH * 0.54)
                let botH = max(1.2 * scale, barH - topH - 0.6 * scale)
                drawBar(
                    on: canvas,
                    x: padX, y: y, w: barW, h: topH,
                    percent: row.percent, remaining: spec.remaining,
                    trackColor: color.withAlpha(0.28 * alpha),
                    fillColor: color.withAlpha(alpha),
                    minFill: 2.0 * scale
                )
                let wColor = ink(Level(percent: weekly.percent))
                drawBar(
                    on: canvas,
                    x: padX, y: y + barH - botH, w: barW, h: botH,
                    percent: weekly.percent, remaining: spec.remaining,
                    trackColor: wColor.withAlpha(0.28 * alpha),
                    fillColor: wColor.withAlpha(alpha),
                    minFill: 2.0 * scale,
                    dotted: weekly.dotted
                )
            } else {
                drawBar(
                    on: canvas,
                    x: padX, y: y, w: barW, h: barH,
                    percent: row.percent, remaining: spec.remaining,
                    trackColor: color.withAlpha(0.28 * alpha),
                    fillColor: color.withAlpha(alpha),
                    minFill: 2.0 * scale
                )
            }
        }

        if spec.badge {
            let dot = 3.6 * scale
            let bx = s - dot - 0.5 * scale
            let by = 0.5 * scale
            canvas.fillEllipse(x: bx - 0.8 * scale, y: by - 0.8 * scale, w: dot + 1.6 * scale, h: dot + 1.6 * scale, color: (taskbarDark ? ColorARGB(0x1E1E1E) : ColorARGB(0xF3F3F3)))
            canvas.fillEllipse(x: bx, y: by, w: dot, h: dot, color: ColorARGB(0x0A84FF))
        }

        return canvas
    }

    static func makeTrayHICON(spec: StatusIconSpec, taskbarDark: Bool) -> HICON? {
        let iconSize = max(16, GetSystemMetrics(SM_CXSMICON))
        let canvas = makeTrayCanvas(spec: spec, size: iconSize, taskbarDark: taskbarDark)
        return canvas.makeHICON()
    }

    /// The app icon resource (ID 1). Nil in a plain `swift build`, which
    /// doesn't link `AppIcon.res`.
    static func loadAppIcon(small: Bool) -> HICON? {
        let size = max(16, GetSystemMetrics(small ? SM_CXSMICON : SM_CXICON))
        let hInstance = GetModuleHandleW(nil)
        return LoadImageW(hInstance, UnsafePointer<WCHAR>(bitPattern: 1), UINT(IMAGE_ICON), size, size, UINT(LR_DEFAULTCOLOR))?
            .assumingMemoryBound(to: HICON__.self)
    }
}
#endif
