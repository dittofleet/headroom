import Foundation
import HeadroomCore

/// Platform-specific release checker and installer (`HeadroomMac.Updater` on
/// macOS, `HeadroomWin.Updater` on Windows).
public protocol AppUpdater: Sendable {
    func latest() async throws -> Version
    func install(_ version: Version, over targetURL: URL) async throws
}

/// Keeps the installed desktop app current: checks every 6 hours and installs
/// newer releases in the background. Callers restart onto it once
/// `restartsItself` and the app is idle, and offer "Restart to Update" until
/// then.
@MainActor
public final class DesktopUpdateController {
    public static let checkInterval: TimeInterval = 6 * 3600
    public static let lastCheckKey = "lastUpdateCheck"
    private static let automaticKey = "autoUpdate"

    private let current: Version?
    private let updater: (any AppUpdater)?
    public let targetURL: URL
    private let store: PreferenceStore
    private var busy = false

    /// Installed on disk and waiting for a restart.
    public private(set) var installed: Version?
    /// Shown under the app version in Settings.
    public private(set) var status: String?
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

    /// Whether an update is installed and may take over without being asked.
    public var restartsItself: Bool { automatic && installed != nil }

    /// Whether to check and restart without being asked. `check` works either
    /// way.
    public var automatic: Bool {
        get { store.bool(forKey: Self.automaticKey, default: true) }
        set { store.set(newValue, forKey: Self.automaticKey); onChange?() }
    }

    /// Called every minute, and checks once per `checkInterval`.
    public func tick(now: Date = Date()) {
        guard installed == nil, automatic else { return }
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
                set(status: "Update failed: \(error.localizedDescription)")
            }
            busy = false
        }
    }

    private func set(status: String) {
        self.status = status
        onChange?()
    }
}
