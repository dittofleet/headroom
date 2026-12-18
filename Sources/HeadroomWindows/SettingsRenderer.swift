#if os(Windows)
import Foundation
import HeadroomAccounts
import HeadroomBorrow
import HeadroomCore
import HeadroomDesktop
import HeadroomWin
import WinSDK

/// Pure layout & GDI+ renderer for the Settings window, shared between the
/// live `SettingsWindow` and `--render-settings out.png`. Mirrors macOS
/// Settings: centered toolbar tabs with provider marks, grouped cards sitting
/// on the window's own background, and auto-fitting window height per tab.
enum SettingsRenderer {
    static let baseWidth: Float = 480
    static let toolbarHeight: Float = 66
    static let contentPadX: Float = 20
    static let contentPadTop: Float = 16
    static let contentPadBottom: Float = 20
    static let sectionGap: Float = 14
    static let cardRadius: Float = 10
    static let rowPadX: Float = 14
    static let maxWindowHeight: Float = 640

    enum Action: Equatable {
        case selectTab(Int)
        case togglePace
        case toggleRemaining
        case toggleStartAtLogin
        case installCLITool
        case uninstallCLITool
        case checkUpdates
        case toggleAutomaticUpdates
        case restartToUpdate
        case toggleEnabled(String)
        case toggleUsesCLI(String)
        case togglePassive(String)
        case openTrayPicker(accountID: String, options: [String], current: String)
        case logOut(String)
        case logIn(String)
        case cancelLogIn
        case addDirectory(String)
        case removeDirectory(id: String, path: String)
    }

    struct HitRegion {
        var rect: RectF
        var action: Action
        var inToolbar: Bool
    }

    struct TabItem {
        var index: Int
        var label: String
        var svgPath: String
        var rect: RectF
    }

    enum Accessory {
        case none
        case toggle(isOn: Bool, action: Action)
        case button(label: String, action: Action)
        case picker(value: String, options: [String], action: Action)
    }

    struct CardRow {
        var title: String
        var subtitle: String?
        var boldTitle: Bool
        var accessory: Accessory
        var accessorySize: (w: Float, h: Float)
        var accessoryRect: RectF?
        var height: Float
    }

    struct Section {
        var header: String?
        var headerY: Float
        var cardRect: RectF
        var rows: [(y: Float, row: CardRow)]
    }

    struct Layout {
        var width: Float
        var contentHeight: Float
        var windowHeight: Float
        var tabs: [TabItem]
        var sections: [Section]
        var regions: [HitRegion]
    }

    struct State {
        var selectedTab: Int
        var showPace: Bool
        var showRemaining: Bool
        var startAtLogin: Bool
        var cliToolState: CLILink.State?
        var updateStatus: String?
        var updateReady: Bool
        var canUpdate: Bool
        var updatesAutomatically: Bool
        var loggingInServiceID: String?
    }

    @MainActor
    static func buildLayout(
        settings: DesktopSettings,
        state: State,
        now: Date = Date(),
        maxWindowHeight: Float = SettingsRenderer.maxWindowHeight,
        measureCanvas: Canvas
    ) -> Layout {
        // Toolbar tabs: General + each provider service
        let tabDefs: [(String, String)] = [("General", SVGPath.gear)] + appServices.map { ($0.name, $0.mark) }
        let tabW: Float = 82
        let tabH: Float = 50
        let tabGap: Float = 8
        let totalTabsW = Float(tabDefs.count) * tabW + Float(max(0, tabDefs.count - 1)) * tabGap
        let tabStartX = (baseWidth - totalTabsW) / 2.0
        let tabY: Float = (toolbarHeight - tabH) / 2.0

        var tabs: [TabItem] = []
        var regions: [HitRegion] = []
        for (idx, (label, path)) in tabDefs.enumerated() {
            let rect = RectF(x: tabStartX + Float(idx) * (tabW + tabGap), y: tabY, w: tabW, h: tabH)
            tabs.append(TabItem(index: idx, label: label, svgPath: path, rect: rect))
            regions.append(HitRegion(rect: rect, action: .selectTab(idx), inToolbar: true))
        }

        // Build sections for the selected tab
        var rawSections: [(header: String?, rows: [CardRow])] = []
        let cardW = baseWidth - contentPadX * 2

        func measureRow(title: String, subtitle: String?, bold: Bool = false, accessory: Accessory) -> CardRow {
            let accSize: (w: Float, h: Float)
            let rightReserve: Float
            switch accessory {
            case .none:
                accSize = (0, 0)
                rightReserve = 0
            case .toggle:
                accSize = (38, 20)
                rightReserve = accSize.w + 14
            case .button(let lbl, _):
                let bw = max(72, ceil(measureCanvas.measureText(lbl, size: 12.5).width) + 24)
                accSize = (bw, 28)
                rightReserve = bw + 14
            case .picker(let val, _, _):
                let pw = max(116, min(176, ceil(measureCanvas.measureText(val, size: 12.5).width) + 36))
                accSize = (pw, 28)
                rightReserve = pw + 14
            }

            let textW = max(80, cardW - rowPadX * 2 - rightReserve)
            if let subtitle, !subtitle.isEmpty {
                let subSize = measureCanvas.measureText(subtitle, size: 11.5, maxWidth: textW, wrap: true)
                let h = max(54, 10 + 18 + 3 + ceil(subSize.height) + 10)
                return CardRow(title: title, subtitle: subtitle, boldTitle: bold, accessory: accessory, accessorySize: accSize, accessoryRect: nil, height: h)
            } else {
                return CardRow(title: title, subtitle: nil, boldTitle: bold, accessory: accessory, accessorySize: accSize, accessoryRect: nil, height: 42)
            }
        }

        if state.selectedTab == 0 {
            var generalRows = [
                measureRow(title: "Show pace marker", subtitle: nil, accessory: .toggle(isOn: state.showPace, action: .togglePace)),
                measureRow(title: "Show remaining instead of used", subtitle: nil, accessory: .toggle(isOn: state.showRemaining, action: .toggleRemaining)),
                measureRow(title: "Start at login", subtitle: nil, accessory: .toggle(isOn: state.startAtLogin, action: .toggleStartAtLogin)),
            ]
            if let cliState = state.cliToolState {
                let cliAccessory: Accessory = switch cliState {
                case .installed: .button(label: "Uninstall", action: .uninstallCLITool)
                case .stale: .button(label: "Repair", action: .installCLITool)
                case .missing, .foreign: .button(label: "Install", action: .installCLITool)
                }
                generalRows.append(measureRow(
                    title: "Command line tool",
                    subtitle: "headroom prints the numbers for agents and scripts",
                    accessory: cliAccessory
                ))
            }
            rawSections.append((nil, generalRows))
            let updateAccessory: Accessory = if state.updateReady {
                .button(label: "Restart to Update", action: .restartToUpdate)
            } else if state.canUpdate {
                .button(label: "Check for Updates", action: .checkUpdates)
            } else {
                .none
            }
            var updateRows = [measureRow(
                title: "Headroom \(windowsAppVersion)",
                subtitle: state.updateStatus,
                accessory: updateAccessory
            )]
            if state.canUpdate {
                updateRows.append(measureRow(
                    title: "Update automatically",
                    subtitle: nil,
                    accessory: .toggle(isOn: state.updatesAutomatically, action: .toggleAutomaticUpdates)
                ))
            }
            rawSections.append((nil, updateRows))
        } else {
            let serviceIndex = state.selectedTab - 1
            if serviceIndex >= 0, serviceIndex < appServices.count {
                let service = appServices[serviceIndex]
                rawSections.append((nil, [measureRow(
                    title: "Enabled",
                    subtitle: nil,
                    accessory: .toggle(isOn: service.isEnabled, action: .toggleEnabled(service.id))
                )]))
                let accounts = settings.logins(for: service)
                let firstPassiveID = accounts.first { !$0.directories.isEmpty }?.id

                for account in accounts {
                    var rows: [CardRow] = []
                    rows.append(measureRow(
                        title: account.displayTitle,
                        subtitle: account.displaySubtitle(for: service),
                        bold: true,
                        accessory: account.isManaged ? .button(label: "Log Out", action: .logOut(account.id)) : .none
                    ))

                    let snapshotChoices = settings.menuBarChoices(for: account, at: now)
                    let currentChoice = settings.shownMenuBarChoice(for: account, at: now)
                    var options = snapshotChoices ?? [currentChoice == hiddenChoice ? stackedChoice : currentChoice]
                    if !options.contains(hiddenChoice) { options.append(hiddenChoice) }

                    rows.append(measureRow(
                        title: "Tray icon",
                        subtitle: nil,
                        accessory: .picker(
                            value: currentChoice,
                            options: options,
                            action: .openTrayPicker(accountID: account.id, options: options, current: currentChoice)
                        )
                    ))

                    if service.refreshesCLICredentials && !account.directories.isEmpty {
                        let desc = account.id == firstPassiveID
                            ? "Never refresh these credentials. While they're expired, the numbers wait for \(service.cli) to refresh them."
                            : nil
                        rows.append(measureRow(
                            title: "Passive mode",
                            subtitle: desc,
                            accessory: .toggle(isOn: settings.isPassive(account.id), action: .togglePassive(account.id))
                        ))
                    }

                    rawSections.append((nil, rows))
                }

                if service.isEnabled, service.login != nil {
                    let loginRow: CardRow
                    if state.loggingInServiceID == service.id {
                        loginRow = measureRow(
                            title: "Waiting for the browser login…",
                            subtitle: nil,
                            accessory: .button(label: "Cancel", action: .cancelLogIn)
                        )
                    } else {
                        loginRow = measureRow(
                            title: "Add a managed login",
                            subtitle: "Headroom's own, leaving \(service.cli) credentials alone",
                            accessory: .button(label: "Log In…", action: .logIn(service.id))
                        )
                    }
                    rawSections.append((nil, [loginRow]))
                }

                if service.isEnabled, let kind = service.directories {
                    var dirRows: [CardRow] = []
                    dirRows.append(measureRow(
                        title: Preferences.abbreviateHome(kind.standard.path),
                        subtitle: "Default",
                        accessory: .toggle(isOn: service.usesCLICredentials, action: .toggleUsesCLI(service.id))
                    ))
                    for dir in service.addedDirectories {
                        dirRows.append(measureRow(
                            title: Preferences.abbreviateHome(dir.path),
                            subtitle: nil,
                            accessory: .button(label: "Remove", action: .removeDirectory(id: dir.id, path: dir.path))
                        ))
                    }
                    dirRows.append(measureRow(
                        title: "Add a directory",
                        subtitle: "Its \(kind.variable), with its own login",
                        accessory: .button(label: "Add…", action: .addDirectory(service.id))
                    ))
                    rawSections.append(("Data Directories", dirRows))
                }
            }
        }

        // Lay out sections vertically
        var sections: [Section] = []
        var y = toolbarHeight + contentPadTop
        for (sIdx, raw) in rawSections.enumerated() {
            if sIdx > 0 { y += sectionGap }
            let headerY = y
            if raw.header != nil {
                y += 22
            }
            let cardTop = y
            var positionedRows: [(y: Float, row: CardRow)] = []
            for var row in raw.rows {
                let rowY = y
                // Compute each accessory rect once for both hit-testing and drawing.
                if row.accessorySize.w > 0 {
                    let ax = contentPadX + cardW - rowPadX - row.accessorySize.w
                    let ay = rowY + (row.height - row.accessorySize.h) / 2.0
                    let rect = RectF(x: ax, y: ay, w: row.accessorySize.w, h: row.accessorySize.h)
                    row.accessoryRect = rect

                    switch row.accessory {
                    case .none:
                        break
                    case .toggle(_, let action):
                        regions.append(HitRegion(rect: RectF(x: rect.x - 4, y: rect.y - 4, w: rect.w + 8, h: rect.h + 8), action: action, inToolbar: false))
                    case .button(_, let action), .picker(_, _, let action):
                        regions.append(HitRegion(rect: rect, action: action, inToolbar: false))
                    }
                }
                positionedRows.append((rowY, row))

                y += row.height
            }

            let cardRect = RectF(x: contentPadX, y: cardTop, w: cardW, h: y - cardTop)
            sections.append(Section(header: raw.header, headerY: headerY, cardRect: cardRect, rows: positionedRows))
        }

        let contentHeight = y + contentPadBottom
        let cap = max(toolbarHeight + 120, min(SettingsRenderer.maxWindowHeight, maxWindowHeight))
        let windowHeight = min(cap, max(toolbarHeight + 120, contentHeight))
        return Layout(
            width: baseWidth,
            contentHeight: contentHeight,
            windowHeight: windowHeight,
            tabs: tabs,
            sections: sections,
            regions: regions
        )
    }

    static func draw(
        layout: Layout,
        selectedTab: Int,
        on canvas: Canvas,
        scale: Float,
        scrollY: Float,
        theme: Theme,
        hoveredAction: Action?
    ) {
        func s(_ v: Float) -> Float { v * scale }

        canvas.clear(theme.windowBg)

        // Draw scrollable body clipped below toolbar
        canvas.setClip(x: 0, y: s(toolbarHeight), w: s(layout.width), h: s(layout.windowHeight - toolbarHeight))

        for section in layout.sections {
            if let header = section.header {
                canvas.drawText(
                    header,
                    x: s(section.cardRect.x + 4),
                    y: s(section.headerY - scrollY + 2),
                    w: s(section.cardRect.w - 8),
                    h: s(18),
                    size: s(12.0),
                    bold: true,
                    color: theme.secondaryText
                )
            }

            let cardY = section.cardRect.y - scrollY
            canvas.fillRoundedRect(
                x: s(section.cardRect.x),
                y: s(cardY),
                w: s(section.cardRect.w),
                h: s(section.cardRect.h),
                radius: s(cardRadius),
                color: theme.cardBg
            )
            canvas.strokeRoundedRect(
                x: s(section.cardRect.x),
                y: s(cardY),
                w: s(section.cardRect.w),
                h: s(section.cardRect.h),
                radius: s(cardRadius),
                width: max(1, s(1)),
                color: theme.cardBorder
            )

            for (rIdx, (rawRowY, row)) in section.rows.enumerated() {
                let rowY = rawRowY - scrollY
                if rIdx > 0 {
                    canvas.fillRect(
                        x: s(section.cardRect.x + rowPadX),
                        y: s(rowY),
                        w: s(section.cardRect.w - rowPadX * 2),
                        h: max(1, s(1)),
                        color: theme.separator
                    )
                }

                // Accessory rendered from the precomputed layout rect.
                var rightReserve: Float = 0
                if let rect = row.accessoryRect {
                    let ax = rect.x, ay = rect.y - scrollY, aw = rect.w, ah = rect.h
                    rightReserve = aw + 14
                    switch row.accessory {
                    case .none:
                        break

                    case .toggle(let isOn, let action):
                        let hovered = hoveredAction == action
                        let trackColor: ColorARGB
                        if isOn {
                            trackColor = hovered ? theme.accent.blended(fraction: 0.14, with: ColorARGB(0xFFFFFF)) : theme.accent
                        } else {
                            trackColor = hovered ? theme.toggleOffTrack.blended(fraction: 0.12, with: theme.primaryText) : theme.toggleOffTrack
                        }
                        canvas.fillRoundedRect(x: s(ax), y: s(ay), w: s(aw), h: s(ah), radius: s(ah / 2), color: trackColor)
                        let knob: Float = 14
                        let pad: Float = 3
                        let kx = isOn ? (ax + aw - knob - pad) : (ax + pad)
                        let ky = ay + pad
                        canvas.fillEllipse(x: s(kx), y: s(ky), w: s(knob), h: s(knob), color: theme.toggleKnob)

                    case .button(let lbl, let action):
                        let hovered = hoveredAction == action
                        canvas.fillRoundedRect(x: s(ax), y: s(ay), w: s(aw), h: s(ah), radius: s(6), color: hovered ? theme.controlHover : theme.controlBg)
                        canvas.strokeRoundedRect(x: s(ax), y: s(ay), w: s(aw), h: s(ah), radius: s(6), width: max(1, s(1)), color: theme.controlBorder)
                        canvas.drawText(
                            lbl,
                            x: s(ax), y: s(ay), w: s(aw), h: s(ah),
                            size: s(12.5), color: theme.primaryText,
                            align: GDIPlus.stringAlignmentCenter,
                            lineAlign: GDIPlus.stringAlignmentCenter,
                            ellipsis: false
                        )

                    case .picker(let val, _, let action):
                        let hovered = hoveredAction == action
                        canvas.fillRoundedRect(x: s(ax), y: s(ay), w: s(aw), h: s(ah), radius: s(6), color: hovered ? theme.controlHover : theme.controlBg)
                        canvas.strokeRoundedRect(x: s(ax), y: s(ay), w: s(aw), h: s(ah), radius: s(6), width: max(1, s(1)), color: theme.controlBorder)
                        canvas.drawText(
                            val,
                            x: s(ax + 10), y: s(ay), w: s(aw - 28), h: s(ah),
                            size: s(12.5), color: theme.primaryText,
                            align: GDIPlus.stringAlignmentNear,
                            lineAlign: GDIPlus.stringAlignmentCenter
                        )
                        let cx = ax + aw - 14
                        let cy = ay + ah / 2.0
                        canvas.drawLine(x1: s(cx - 3.5), y1: s(cy - 1.5), x2: s(cx), y2: s(cy + 2.0), width: max(1, s(1.4)), color: theme.secondaryText)
                        canvas.drawLine(x1: s(cx), y1: s(cy + 2.0), x2: s(cx + 3.5), y2: s(cy - 1.5), width: max(1, s(1.4)), color: theme.secondaryText)
                    }
                }

                // Title + optional subtitle
                let textX = section.cardRect.x + rowPadX
                let textW = max(60, section.cardRect.w - rowPadX * 2 - rightReserve)
                if let subtitle = row.subtitle, !subtitle.isEmpty {
                    canvas.drawText(
                        row.title,
                        x: s(textX), y: s(rowY + 10), w: s(textW), h: s(18),
                        size: s(13.0), bold: row.boldTitle, color: theme.primaryText
                    )
                    canvas.drawText(
                        subtitle,
                        x: s(textX), y: s(rowY + 30), w: s(textW), h: s(row.height - 36),
                        size: s(11.5), color: theme.secondaryText, wrap: true, ellipsis: false
                    )
                } else {
                    canvas.drawText(
                        row.title,
                        x: s(textX), y: s(rowY), w: s(textW), h: s(row.height),
                        size: s(13.0), bold: row.boldTitle, color: theme.primaryText,
                        lineAlign: GDIPlus.stringAlignmentCenter
                    )
                }
            }
        }

        canvas.resetClip()

        // Top toolbar background + subtle separator
        canvas.fillRect(x: 0, y: 0, w: s(layout.width), h: s(toolbarHeight), color: theme.windowBg)
        canvas.fillRect(x: 0, y: s(toolbarHeight - 1), w: s(layout.width), h: max(1, s(1)), color: theme.separator)

        // Draw centered toolbar tabs with each provider's vector mark
        for tab in layout.tabs {
            let selected = tab.index == selectedTab
            let hovered = hoveredAction == .selectTab(tab.index)
            if selected {
                canvas.fillRoundedRect(
                    x: s(tab.rect.x), y: s(tab.rect.y), w: s(tab.rect.w), h: s(tab.rect.h),
                    radius: s(8), color: theme.tabActiveBg
                )
            } else if hovered {
                canvas.fillRoundedRect(
                    x: s(tab.rect.x), y: s(tab.rect.y), w: s(tab.rect.w), h: s(tab.rect.h),
                    radius: s(8), color: theme.tabHoverBg
                )
            }

            let iconSize: Float = 19
            let iconX = tab.rect.x + (tab.rect.w - iconSize) / 2.0
            let iconY = tab.rect.y + 7
            let iconColor = selected ? theme.accent : (hovered ? theme.primaryText : theme.secondaryText)
            SVGPath.draw(tab.svgPath, on: canvas, x: s(iconX), y: s(iconY), size: s(iconSize), color: iconColor)

            canvas.drawText(
                tab.label,
                x: s(tab.rect.x + 2), y: s(tab.rect.y + 29), w: s(tab.rect.w - 4), h: s(16),
                size: s(11.0), bold: selected,
                color: selected ? theme.primaryText : theme.secondaryText,
                align: GDIPlus.stringAlignmentCenter,
                ellipsis: false
            )
        }
    }

    @MainActor
    static func renderPNG(
        engine: Engine,
        state: State,
        to path: String,
        dark: Bool,
        now: Date = Date()
    ) -> Bool {
        let theme = dark ? Theme.dark : Theme.light
        let scale: Float = 2.0
        let measure = Canvas(width: 16, height: 16, clearText: false)
        let layout = buildLayout(settings: DesktopSettings(engine: engine), state: state, now: now, measureCanvas: measure)
        let canvas = Canvas(
            width: Int32(ceil(layout.width * scale)),
            height: Int32(ceil(layout.windowHeight * scale)),
            clearText: false
        )
        draw(
            layout: layout,
            selectedTab: state.selectedTab,
            on: canvas,
            scale: scale,
            scrollY: 0,
            theme: theme,
            hoveredAction: nil
        )
        return canvas.savePNG(to: path)
    }
}
#endif
