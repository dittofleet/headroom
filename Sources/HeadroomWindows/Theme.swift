#if os(Windows)
import Foundation
import HeadroomCore
import HeadroomWin
import WinSDK

struct Theme {
    let isDark: Bool
    let background: ColorARGB
    let windowBg: ColorARGB
    let cardBg: ColorARGB
    let cardBorder: ColorARGB
    let controlBg: ColorARGB
    let controlHover: ColorARGB
    let controlBorder: ColorARGB
    let tabActiveBg: ColorARGB
    let tabHoverBg: ColorARGB
    let toggleOffTrack: ColorARGB
    let toggleKnob: ColorARGB
    let surfaceBar: ColorARGB
    let border: ColorARGB
    let separator: ColorARGB
    let hoverFill: ColorARGB
    let primaryText: ColorARGB
    let secondaryText: ColorARGB
    let tertiaryText: ColorARGB
    let accent: ColorARGB
    let warning: ColorARGB
    let critical: ColorARGB
    let track: ColorARGB
    let paceTick: ColorARGB

    static let dark = Theme(
        isDark: true,
        background: ColorARGB(0x232325),
        windowBg: ColorARGB(0x1E1E20),
        cardBg: ColorARGB(0x28282B),
        cardBorder: ColorARGB(0x36363A),
        controlBg: ColorARGB(0x343438),
        controlHover: ColorARGB(0x3F3F45),
        controlBorder: ColorARGB(0x47474D),
        tabActiveBg: ColorARGB(0x333338),
        tabHoverBg: ColorARGB(0x2A2A2E),
        toggleOffTrack: ColorARGB(0x48484D),
        toggleKnob: ColorARGB(0xFFFFFF),
        surfaceBar: ColorARGB(0x2E2E31),
        border: ColorARGB(0x3C3C40),
        separator: ColorARGB(0x343438),
        hoverFill: ColorARGB(0x323236),
        primaryText: ColorARGB(0xF3F3F5),
        secondaryText: ColorARGB(0xA1A1A6),
        tertiaryText: ColorARGB(0x7C7C82),
        accent: ColorARGB(0x0A84FF),
        warning: ColorARGB(0xFF9F0A),
        critical: ColorARGB(0xFF453A),
        track: ColorARGB(0xFFFFFF).withAlpha(0.14),
        paceTick: ColorARGB(0xFFFFFF).withAlpha(0.75)
    )

    static let light = Theme(
        isDark: false,
        background: ColorARGB(0xF9F9FB),
        windowBg: ColorARGB(0xF3F3F6),
        cardBg: ColorARGB(0xFFFFFF),
        cardBorder: ColorARGB(0xE2E2E7),
        controlBg: ColorARGB(0xF7F7FA),
        controlHover: ColorARGB(0xECECF1),
        controlBorder: ColorARGB(0xD2D2D8),
        tabActiveBg: ColorARGB(0xE4E4EA),
        tabHoverBg: ColorARGB(0xEBEBF0),
        toggleOffTrack: ColorARGB(0xCFCFD6),
        toggleKnob: ColorARGB(0xFFFFFF),
        surfaceBar: ColorARGB(0xECECF0),
        border: ColorARGB(0xD4D4D8),
        separator: ColorARGB(0xE8E8ED),
        hoverFill: ColorARGB(0xE8E8ED),
        primaryText: ColorARGB(0x18181B),
        secondaryText: ColorARGB(0x52525B),
        tertiaryText: ColorARGB(0x71717A),
        accent: ColorARGB(0x007AFF),
        warning: ColorARGB(0xE07A00),
        critical: ColorARGB(0xD92D20),
        track: ColorARGB(0x000000).withAlpha(0.11),
        paceTick: ColorARGB(0x000000).withAlpha(0.65)
    )

    func color(for level: Level) -> ColorARGB? {
        switch level {
        case .normal: return nil
        case .warning: return warning
        case .critical: return critical
        }
    }

    /// Reads Windows' `AppsUseLightTheme` (0 = dark, 1 = light).
    static var currentApp: Theme {
        readPersonalizeDword("AppsUseLightTheme", default: 0) == 0 ? .dark : .light
    }

    /// Reads Windows' `SystemUsesLightTheme` (0 = dark taskbar, 1 = light taskbar).
    static var isTaskbarDark: Bool {
        readPersonalizeDword("SystemUsesLightTheme", default: 0) == 0
    }

    private static func readPersonalizeDword(_ name: String, default fallback: DWORD) -> DWORD {
        Registry.dword("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", name) ?? fallback
    }
}
#endif
