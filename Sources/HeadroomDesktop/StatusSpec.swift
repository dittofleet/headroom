import Foundation
import HeadroomCore

/// The parts of the menu / flyout that don't come from the engine.
public struct MenuChrome: Equatable, Sendable {
    public var updateStatus: String?
    public var updateDetail: String?
    public var updateReady: Bool
    public var canUpdate: Bool
    public var showPace: Bool
    public var showNumbers: Bool
    public var showRemaining: Bool
    public var menuBarLimits: [String: String]

    public init(
        updateStatus: String? = nil,
        updateDetail: String? = nil,
        updateReady: Bool = false,
        canUpdate: Bool = false,
        showPace: Bool = true,
        showNumbers: Bool = true,
        showRemaining: Bool = false,
        menuBarLimits: [String: String] = [:]
    ) {
        self.updateStatus = updateStatus
        self.updateDetail = updateDetail
        self.updateReady = updateReady
        self.canUpdate = canUpdate
        self.showPace = showPace
        self.showNumbers = showNumbers
        self.showRemaining = showRemaining
        self.menuBarLimits = menuBarLimits
    }
}

/// Platform-independent specification of the status icon (menu bar on macOS,
/// system tray icon & tooltip on Windows). Equal specs draw the same image.
public struct StatusIconSpec: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var name: String
        public var glyph: String
        public var label: String?
        public var percent: Double?
        public var weekly: Lane?
        public var stale: Bool
    }

    public struct Lane: Equatable, Sendable {
        public var label: String
        public var percent: Double
        public var dotted: Bool
    }

    public var rows: [Row]
    public var badge: Bool
    public var numbers: Bool
    public var remaining: Bool

    /// A row per account Settings doesn't hide, excluding those that have
    /// never had numbers and failed to get any (e.g. unsigned-in CLIs).
    @MainActor
    public static func make(engine: Engine, chrome: MenuChrome, now: Date) -> StatusIconSpec {
        let visible = engine.providers.filter { chrome.menuBarLimits[$0.id] != hiddenChoice }
        let candidates = visible.isEmpty ? engine.providers : visible
        let shown = candidates.filter { engine.state($0).snapshot != nil || engine.state($0).lastError == nil }
        let rows = (shown.isEmpty ? candidates : shown).map { provider -> Row in
            let snapshot = engine.state(provider).snapshot
            let choice = chrome.menuBarLimits[provider.id]
            let headline = snapshot?.headline(at: now, preferring: choice)
            let stack = snapshot?.stacked(at: now, choosing: choice)
            return Row(
                name: provider.name,
                glyph: provider.glyph,
                label: headline?.label,
                percent: headline?.percent(at: now),
                weekly: stack.map { Lane(label: $0.bottom.label, percent: $0.bottom.percent(at: now), dotted: $0.replacesWeekly) },
                stale: snapshot?.isStale(at: now) ?? true
            )
        }
        return StatusIconSpec(rows: rows, badge: chrome.updateReady, numbers: chrome.showNumbers, remaining: chrome.showRemaining)
    }

    /// Reads out what the icon shows, a stacked weekly limit included.
    public func accessibilitySummary() -> String {
        func percent(_ used: Double) -> String {
            Format.percent(used, remaining: remaining) + (remaining ? " left" : "")
        }
        if rows.isEmpty { return "Headroom" }
        return rows.map { row in
            let front = [row.name, row.label, row.percent.map(percent) ?? "unknown"].compactMap { $0 }.joined(separator: " ")
            let weekly = row.weekly.map { "\($0.label) \(percent($0.percent))" }
            return [front, weekly].compactMap { $0 }.joined(separator: ", ")
        }.joined(separator: ". ")
    }

    /// Concise multi-line tooltip for the Windows tray icon (fits within 127 chars).
    public func tooltipSummary() -> String {
        func percent(_ used: Double) -> String {
            Format.percent(used, remaining: remaining) + (remaining ? " left" : "")
        }
        let lines = rows.map { row -> String in
            let main = row.percent.map(percent) ?? "–"
            if let weekly = row.weekly {
                return "\(row.name): \(main), \(weekly.label) \(percent(weekly.percent))"
            }
            return "\(row.name): \(main)"
        }
        let text = lines.isEmpty ? "Headroom" : lines.joined(separator: "\n")
        return text.count <= 127 ? text : String(text.prefix(126)) + "…"
    }
}
