#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomDesktop
import WinSDK

/// Shared layout & GDI+ renderer for both the live Windows tray flyout and
/// `--render out.png`, ensuring the two never drift apart.
enum FlyoutRenderer {
    static let baseWidth: Float = 276
    static let inset: Float = 14
    static let paddingY: Float = 6

    enum ActionID: Equatable {
        case settings
        case checkUpdates
        case restartToUpdate
        case quit
    }

    enum HitTarget: Equatable {
        case action(ActionID)
        case openURL(URL)
        case toggleEmail(String)
    }

    struct InteractiveRegion {
        var rect: RectF
        var target: HitTarget
    }

    enum Row {
        case header(name: String, plan: String?, accountID: String, email: String?, usageURL: URL?, freshness: MenuSection.Freshness, detailIsProblem: Bool)
        case limit(Limit, stale: Bool, showPace: Bool, remaining: Bool)
        case notice(String, height: Float)
        case separator
        case action(title: String, id: ActionID)
        case about(version: String, status: String?)

        var height: Float {
            switch self {
            case .header: return 26
            case .limit: return 46
            case .notice(_, let h): return h
            case .separator: return 11
            case .action: return 26
            case .about: return 24
            }
        }
    }

    struct Layout {
        var width: Float
        var height: Float
        var rows: [(y: Float, row: Row)]
        var regions: [InteractiveRegion]
    }

    @MainActor
    static func buildLayout(
        engine: Engine,
        chrome: MenuChrome,
        appVersion: String,
        now: Date,
        measureCanvas: Canvas
    ) -> Layout {
        var rows: [Row] = []
        func addNotice(_ notice: String) {
            let text = "⚠ " + notice
            let measured = measureCanvas.measureText(text, size: 11, maxWidth: baseWidth - inset * 2, wrap: true)
            rows.append(.notice(text, height: ceil(measured.height) + 10))
        }

        for section in MenuSection.build(engine: engine, now: now) {
            rows.append(.header(
                name: section.name,
                plan: section.plan,
                accountID: section.id,
                email: section.email,
                usageURL: section.usageURL,
                freshness: section.freshness,
                detailIsProblem: section.detailIsProblem
            ))

            for limit in section.limits {
                rows.append(.limit(limit, stale: section.stale, showPace: chrome.showPace, remaining: chrome.showRemaining))
            }

            if let notice = section.notice { addNotice(notice) }

            rows.append(.separator)
        }

        rows.append(.action(title: "Settings…", id: .settings))
        rows.append(.separator)
        rows.append(.about(version: "Headroom \(appVersion)", status: chrome.updateStatus))
        if let detail = chrome.updateDetail { addNotice(detail) }
        if chrome.updateReady {
            rows.append(.action(title: "Restart to Update", id: .restartToUpdate))
        } else if chrome.canUpdate {
            rows.append(.action(title: "Check for Updates", id: .checkUpdates))
        }
        rows.append(.action(title: "Quit Headroom", id: .quit))

        var positioned: [(y: Float, row: Row)] = []
        var regions: [InteractiveRegion] = []
        var y = paddingY
        for row in rows {
            let h = row.height
            positioned.append((y, row))
            switch row {
            case .header(_, _, let accountID, let email, let usageURL, _, _):
                if let url = usageURL {
                    let linkW: Float = 20
                    regions.append(InteractiveRegion(
                        rect: RectF(x: baseWidth - inset - linkW + 4, y: y, w: linkW, h: h),
                        target: .openURL(url)
                    ))
                }
                if email != nil {
                    let rightReserve: Float = usageURL != nil ? 24 : 0
                    regions.append(InteractiveRegion(
                        rect: RectF(x: inset, y: y, w: baseWidth - inset * 2 - rightReserve, h: h),
                        target: .toggleEmail(accountID)
                    ))
                }
            case .action(_, let id):
                regions.append(InteractiveRegion(
                    rect: RectF(x: 6, y: y + 1, w: baseWidth - 12, h: h - 2),
                    target: .action(id)
                ))
            default:
                break
            }
            y += h
        }

        return Layout(width: baseWidth, height: y + paddingY, rows: positioned, regions: regions)
    }

    static func draw(
        layout: Layout,
        on canvas: Canvas,
        offsetX: Float = 0,
        offsetY: Float = 0,
        scale: Float,
        theme: Theme,
        revealedEmails: Set<String>,
        hoveredTarget: HitTarget?,
        now: Date
    ) {
        func sx(_ v: Float) -> Float { (v + offsetX) * scale }
        func sy(_ v: Float) -> Float { (v + offsetY) * scale }
        func s(_ v: Float) -> Float { v * scale }

        for (y, row) in layout.rows {
            let h = row.height

            switch row {
            case .header(let name, let plan, let accountID, let email, let usageURL, let freshness, let detailIsProblem):
                let detail = freshness.formatted(at: now)
                var rightEdge = layout.width - inset
                if usageURL != nil {
                    let arrowW: Float = 14
                    let arrowX = rightEdge - arrowW + 2
                    let arrowColor = (hoveredTarget == .openURL(usageURL!)) ? theme.primaryText : theme.tertiaryText
                    canvas.drawText(
                        "↗",
                        x: sx(arrowX), y: sy(y + 4), w: s(arrowW), h: s(h - 4),
                        size: s(11.5), bold: true, color: arrowColor,
                        align: GDIPlus.stringAlignmentFar, ellipsis: false
                    )
                    rightEdge -= arrowW + 2
                }

                let detailSize = canvas.measureText(detail, size: s(11.0))
                let detailW = detailSize.width / scale + 2
                canvas.drawText(
                    detail,
                    x: sx(rightEdge - detailW), y: sy(y + 6), w: s(detailW + 2), h: s(18),
                    size: s(11.0), color: detailIsProblem ? theme.warning : theme.tertiaryText,
                    align: GDIPlus.stringAlignmentFar, ellipsis: false
                )

                let maxTitleW = max(20, rightEdge - detailW - inset - 8)
                let nameSize = canvas.measureText(name, size: s(13.5), bold: true)
                let nameW = min(maxTitleW, nameSize.width / scale + 2)
                canvas.drawText(
                    name,
                    x: sx(inset), y: sy(y + 4), w: s(nameW), h: s(20),
                    size: s(13.5), bold: true, color: theme.primaryText
                )

                var cursorX = inset + nameW + 4
                if let plan, !plan.isEmpty, cursorX < inset + maxTitleW {
                    let planSize = canvas.measureText(plan, size: s(11.0))
                    let planW = min(inset + maxTitleW - cursorX, planSize.width / scale + 2)
                    canvas.drawText(
                        plan,
                        x: sx(cursorX), y: sy(y + 6), w: s(planW), h: s(18),
                        size: s(11.0), color: theme.secondaryText
                    )
                    cursorX += planW + 4
                }

                if let email, revealedEmails.contains(accountID), cursorX < inset + maxTitleW {
                    canvas.drawText(
                        email,
                        x: sx(cursorX), y: sy(y + 6), w: s(inset + maxTitleW - cursorX), h: s(18),
                        size: s(10.5), color: theme.tertiaryText
                    )
                }

            case .limit(let limit, let stale, let showPace, let remaining):
                let percent = limit.percent(at: now)
                let level = Level(percent: percent)
                let accent = theme.color(for: level) ?? theme.accent

                let valueStr = Format.percent(percent, remaining: remaining)
                let valueSize = canvas.measureText(valueStr, size: s(12.0), bold: true)
                let valueW = valueSize.width / scale + 4
                let valueColor = stale ? theme.secondaryText : (theme.color(for: level) ?? theme.primaryText)

                canvas.drawText(
                    limit.label,
                    x: sx(inset), y: sy(y + 3), w: s(layout.width - inset * 2 - valueW - 6), h: s(17),
                    size: s(12.0), color: theme.primaryText
                )
                canvas.drawText(
                    valueStr,
                    x: sx(layout.width - inset - valueW), y: sy(y + 3), w: s(valueW), h: s(17),
                    size: s(12.0), bold: true, color: valueColor,
                    align: GDIPlus.stringAlignmentFar, ellipsis: false
                )

                let trackX = inset
                let trackY = y + 23
                let trackW = layout.width - inset * 2
                let trackH: Float = 5.5
                StatusIconRenderer.drawBar(
                    on: canvas,
                    x: sx(trackX), y: sy(trackY), w: s(trackW), h: s(trackH),
                    percent: percent, remaining: remaining,
                    trackColor: theme.track,
                    fillColor: accent.withAlpha(stale ? 0.5 : 1.0),
                    minFill: s(trackH)
                )

                if showPace, let elapsed = limit.elapsedFraction(at: now) {
                    let frac = Float(remaining ? 1.0 - elapsed : elapsed)
                    let tickX = trackX + trackW * frac
                    canvas.fillRoundedRect(
                        x: sx(tickX - 0.85), y: sy(trackY - 2.2),
                        w: s(1.7), h: s(trackH + 4.4),
                        radius: s(0.85),
                        color: theme.paceTick
                    )
                }

                let resetStr = Format.reset(limit.resetsAt, now: now)
                let countdown = Format.countdown(limit.resetsAt, now: now)
                let cdW: Float = countdown.map { canvas.measureText($0, size: s(10.5)).width / scale + 4 } ?? 0
                canvas.drawText(
                    resetStr,
                    x: sx(inset), y: sy(y + 31), w: s(layout.width - inset * 2 - cdW - 6), h: s(14),
                    size: s(10.5), color: theme.secondaryText
                )
                if let countdown {
                    canvas.drawText(
                        countdown,
                        x: sx(layout.width - inset - cdW), y: sy(y + 31), w: s(cdW), h: s(14),
                        size: s(10.5), color: theme.secondaryText,
                        align: GDIPlus.stringAlignmentFar, ellipsis: false
                    )
                }

            case .notice(let text, _):
                canvas.drawText(
                    text,
                    x: sx(inset), y: sy(y + 4), w: s(layout.width - inset * 2), h: s(h - 6),
                    size: s(11.0), color: theme.warning, wrap: true, ellipsis: false
                )

            case .separator:
                canvas.fillRect(
                    x: sx(inset), y: sy(y + 5),
                    w: s(layout.width - inset * 2), h: max(1, s(1)),
                    color: theme.separator
                )

            case .action(let title, let id):
                if hoveredTarget == .action(id) {
                    canvas.fillRoundedRect(
                        x: sx(6), y: sy(y + 1),
                        w: s(layout.width - 12), h: s(h - 2),
                        radius: s(5),
                        color: theme.hoverFill
                    )
                }
                canvas.drawText(
                    title,
                    x: sx(inset), y: sy(y + 4), w: s(layout.width - inset * 2), h: s(h - 6),
                    size: s(12.5), color: theme.primaryText
                )

            case .about(let version, let status):
                canvas.drawText(
                    version,
                    x: sx(inset), y: sy(y + 4), w: s(layout.width - inset * 2), h: s(18),
                    size: s(12.0), color: theme.tertiaryText
                )
                if let status {
                    canvas.drawText(
                        status,
                        x: sx(inset), y: sy(y + 5), w: s(layout.width - inset * 2), h: s(16),
                        size: s(11.0), color: theme.tertiaryText,
                        align: GDIPlus.stringAlignmentFar, ellipsis: false
                    )
                }
            }
        }
    }

    /// Renders a 2x HiDPI preview PNG showing the Windows taskbar tray icon
    /// strip plus the live flyout below it (`--render out.png`).
    @MainActor
    static func renderPNG(
        engine: Engine,
        chrome: MenuChrome,
        appVersion: String,
        to path: String,
        dark: Bool,
        now: Date = Date()
    ) -> Bool {
        let theme = dark ? Theme.dark : Theme.light
        let scale: Float = 2.0
        let measure = Canvas(width: 16, height: 16)
        let layout = buildLayout(
            engine: engine,
            chrome: chrome,
            appVersion: appVersion,
            now: now,
            measureCanvas: measure
        )

        let taskbarH: Float = 32
        let gap: Float = 8
        let outerPad: Float = 8
        let totalW = layout.width + outerPad * 2
        let totalH = outerPad + layout.height + gap + taskbarH + outerPad

        let canvas = Canvas(width: Int32(ceil(totalW * scale)), height: Int32(ceil(totalH * scale)), clearText: false)
        canvas.clear(dark ? ColorARGB(0x161618) : ColorARGB(0xE4E4E8))

        // Flyout card with subtle border
        let cardX = outerPad
        let cardY = outerPad
        canvas.fillRoundedRect(
            x: cardX * scale, y: cardY * scale,
            w: layout.width * scale, h: layout.height * scale,
            radius: 10 * scale,
            color: theme.background
        )
        canvas.strokeRoundedRect(
            x: cardX * scale, y: cardY * scale,
            w: layout.width * scale, h: layout.height * scale,
            radius: 10 * scale,
            width: 1 * scale,
            color: theme.border
        )

        draw(
            layout: layout,
            on: canvas,
            offsetX: cardX,
            offsetY: cardY,
            scale: scale,
            theme: theme,
            revealedEmails: [],
            hoveredTarget: nil,
            now: now
        )

        // Windows taskbar strip at the bottom with the live tray icon & clock
        let barY = cardY + layout.height + gap
        canvas.fillRoundedRect(
            x: outerPad * scale, y: barY * scale,
            w: layout.width * scale, h: taskbarH * scale,
            radius: 8 * scale,
            color: theme.surfaceBar
        )
        canvas.strokeRoundedRect(
            x: outerPad * scale, y: barY * scale,
            w: layout.width * scale, h: taskbarH * scale,
            radius: 8 * scale,
            width: 1 * scale,
            color: theme.border
        )

        let spec = StatusIconSpec.make(engine: engine, chrome: chrome, now: now)
        let trayPx = Int32(18 * scale)
        let trayCanvas = StatusIconRenderer.makeTrayCanvas(spec: spec, size: trayPx, taskbarDark: dark)
        let clockFormatter = DateFormatter()
        clockFormatter.dateFormat = "h:mm a"
        let clockStr = clockFormatter.string(from: now)
        let clockW: Float = 56
        let trayX = outerPad + layout.width - inset - clockW - 22
        let trayY = barY + (taskbarH - 18) / 2

        // Highlight pill around active tray icon
        canvas.fillRoundedRect(
            x: (trayX - 5) * scale, y: (barY + 4) * scale,
            w: 28 * scale, h: (taskbarH - 8) * scale,
            radius: 5 * scale,
            color: theme.hoverFill
        )
        canvas.drawImage(trayCanvas, x: Int32(trayX * scale), y: Int32(trayY * scale), w: trayPx, h: trayPx)

        canvas.drawText(
            clockStr,
            x: (outerPad + layout.width - inset - clockW) * scale,
            y: (barY + 8) * scale,
            w: clockW * scale,
            h: 18 * scale,
            size: 11 * scale,
            color: theme.secondaryText,
            align: GDIPlus.stringAlignmentFar,
            ellipsis: false
        )

        return canvas.savePNG(to: path)
    }
}
#endif
