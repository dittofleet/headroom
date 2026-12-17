import Foundation
import HeadroomCore

/// Platform-specific release checker and installer (`HeadroomMac.Updater` on
/// macOS, `HeadroomWin.Updater` on Windows).
public protocol AppUpdater: Sendable {
    func latest() async throws -> Version
    func install(_ version: Version, over targetURL: URL) async throws
}

/// Keeps the installed desktop app current: checks every 6 hours and installs
/// newer releases in the background. Never restarts on its own: callers offer
/// "Restart to Update" once `installed` is set.
@MainActor
public final class DesktopUpdateController {
    public static let checkInterval: TimeInterval = 6 * 3600
    public static let lastCheckKey = "lastUpdateCheck"
    public static let enabledKey = "autoUpdate"

    private let current: Version?
    private let updater: (any AppUpdater)?
    public let targetURL: URL
    private let store: PreferenceStore
    private var busy = false

    /// Installed on disk and waiting for a restart.
    public private(set) var installed: Version?
    /// Short status shown next to the app version in the menu / flyout.
    public private(set) var status: String?
    /// Full reason behind a failed update, for tooltips.
    public private(set) var detail: String?
    public var onChange: (() -> Void)?

    public init(
        currentVersion: String,
        updater: (any AppUpdater)?,
        targetURL: URL,
        store: PreferenceStore = .shared
    ) {
        self.current = Version(currentVersion)
        self.updater = self.current != nil ? updater : nil
        self.targetURL = targetURL
        self.store = store
    }

    public var canUpdate: Bool { updater != nil }

    /// Called every minute, and checks once per `checkInterval`.
    public func tick(now: Date = Date()) {
        guard installed == nil, store.bool(forKey: Self.enabledKey, default: true) else { return }
        let last = store.double(forKey: Self.lastCheckKey).map(Date.init(timeIntervalSince1970:)) ?? .distantPast
        // A clock set backwards must not postpone the next check forever.
        if now.timeIntervalSince(last) >= Self.checkInterval || last > now {
            check(now: now)
        }
    }

    @discardableResult
    public func check(now: Date = Date()) -> Task<Void, Never>? {
        guard let updater, let current, !busy, installed == nil else { return nil }
        busy = true
        // Recorded up front: a failing check waits its turn like any other.
        store.set(now.timeIntervalSince1970, forKey: Self.lastCheckKey)
        set(status: "Checking for updates…")
        let targetURL = self.targetURL
        return Task {
            do {
                let latest = try await updater.latest()
                if latest > current {
                    set(status: "Installing \(latest)…")
                    try await updater.install(latest, over: targetURL)
                    installed = latest
                    set(status: "\(latest) is ready")
                } else {
                    set(status: "Up to date")
                }
            } catch {
                set(status: "Update failed", detail: error.localizedDescription)
            }
            busy = false
        }
    }

    private func set(status: String, detail: String? = nil) {
        self.status = status
        self.detail = detail
        onChange?()
    }
}
