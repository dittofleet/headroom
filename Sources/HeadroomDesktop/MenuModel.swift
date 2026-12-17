import Foundation
import HeadroomCore

/// Platform-independent presentation model for one provider section in the
/// desktop menu / tray flyout. Both macOS and Windows build their rows from
/// this so ordering, freshness, staleness, limits, and notices never drift.
public struct MenuSection: Equatable, Sendable {
    public enum Freshness: Equatable, Sendable {
        case text(String)
        case age(since: Date)

        public func formatted(at now: Date) -> String {
            switch self {
            case .text(let string): return string
            case .age(let date): return Format.age(date, now: now)
            }
        }
    }

    public var id: String
    public var name: String
    public var plan: String?
    public var email: String?
    public var usageURL: URL?
    public var freshness: Freshness
    public var stale: Bool
    public var detailIsProblem: Bool
    public var limits: [Limit]
    public var notice: String?

    @MainActor
    public static func build(engine: Engine, now: Date) -> [MenuSection] {
        engine.providers.map { provider in
            let state = engine.state(provider)
            let fetching = engine.isFetching(provider)
            let stale = state.snapshot?.isStale(at: now) ?? true
            let freshness: Freshness = fetching
                ? .text("Updating…")
                : state.snapshot.map { .age(since: $0.fetchedAt) } ?? .text("No data")
            return MenuSection(
                id: provider.id,
                name: provider.name,
                plan: state.snapshot?.plan,
                email: (provider as? DesktopAccount)?.email,
                usageURL: provider.usageURL,
                freshness: freshness,
                stale: stale,
                detailIsProblem: stale && !fetching,
                limits: state.snapshot?.limits ?? [],
                notice: state.notice(at: now)
            )
        }
    }
}

extension MenuChrome {
    @MainActor
    public static func current(updates: DesktopUpdateController) -> MenuChrome {
        MenuChrome(
            updateStatus: updates.status,
            updateDetail: updates.detail,
            updateReady: updates.installed != nil,
            canUpdate: updates.canUpdate,
            showPace: Preferences.showPace,
            showNumbers: Preferences.showNumbers,
            showRemaining: Preferences.showRemaining,
            menuBarLimits: Preferences.menuBarLimits
        )
    }
}
