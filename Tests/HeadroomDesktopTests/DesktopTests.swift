import Foundation
import Testing
@testable import HeadroomCore
@testable import HeadroomDesktop

private let now = Date(timeIntervalSince1970: 1_750_000_000)

private struct DummyProvider: Provider {
    var id: String
    var name: String
    var glyph: String
    var usageURL: URL? = URL(string: "https://example.com/usage")
    func fetch() async -> Result<Snapshot, FetchFailure> { .failure(FetchFailure("unused")) }
}

private actor FakeUpdater: AppUpdater {
    var latestResult: Result<Version, Error>
    var installError: Error?
    private(set) var latestCalls = 0
    private(set) var installedVersions: [Version] = []

    init(latest: Result<Version, Error>, installError: Error? = nil) {
        self.latestResult = latest
        self.installError = installError
    }

    func latest() async throws -> Version {
        latestCalls += 1
        return try latestResult.get()
    }

    func install(_ version: Version, over targetURL: URL) async throws {
        if let installError { throw installError }
        installedVersions.append(version)
    }
}

@MainActor @Test func desktopUpdateControllerChecksAndInstallsNewerVersion() async throws {
    let store = PreferenceStore.ephemeral()
    let target = URL(fileURLWithPath: "/tmp/Headroom")
    let updater = FakeUpdater(latest: .success(try #require(Version("v1.2.0"))))
    let controller = DesktopUpdateController(
        currentVersion: "1.1.0",
        updater: updater,
        targetURL: target,
        store: store
    )

    #expect(controller.canUpdate)
    var changes = 0
    controller.onChange = { changes += 1 }

    await controller.check(now: now)?.value
    #expect(controller.installed == Version("v1.2.0"))
    #expect(controller.status == "v1.2.0 is ready")
    #expect(controller.detail == nil)
    #expect(await updater.installedVersions == [try #require(Version("v1.2.0"))])
    #expect(changes >= 2)

    // Once installed, further checks are no-ops until restart.
    #expect(controller.check(now: now.addingTimeInterval(DesktopUpdateController.checkInterval + 1)) == nil)
}

@MainActor @Test func desktopUpdateControllerHandlesUpToDateAndErrorsAndInterval() async throws {
    let store = PreferenceStore.ephemeral()
    let target = URL(fileURLWithPath: "/tmp/Headroom")

    // Dev builds never self-update.
    let dev = DesktopUpdateController(currentVersion: "dev", updater: FakeUpdater(latest: .success(try #require(Version("v9.0.0")))), targetURL: target, store: store)
    #expect(!dev.canUpdate)
    #expect(dev.check(now: now) == nil)

    // Up-to-date release records last check and respects 6h interval.
    let upToDateUpdater = FakeUpdater(latest: .success(try #require(Version("v1.0.0"))))
    let controller = DesktopUpdateController(currentVersion: "1.0.0", updater: upToDateUpdater, targetURL: target, store: store)
    await controller.check(now: now)?.value
    #expect(controller.status == "Up to date")
    #expect(controller.installed == nil)
    #expect(await upToDateUpdater.latestCalls == 1)

    // Too soon -> tick does nothing.
    controller.tick(now: now.addingTimeInterval(3600))
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(await upToDateUpdater.latestCalls == 1)

    // Clock set backwards triggers a check rather than waiting forever.
    controller.tick(now: now.addingTimeInterval(-60))
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(await upToDateUpdater.latestCalls == 2)

    // Disabled autoUpdate skips tick.
    store.set(false, forKey: DesktopUpdateController.enabledKey)
    controller.tick(now: now.addingTimeInterval(DesktopUpdateController.checkInterval * 2))
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(await upToDateUpdater.latestCalls == 2)

    // Failures surface a short status and detailed reason.
    let failing = DesktopUpdateController(
        currentVersion: "1.0.0",
        updater: FakeUpdater(latest: .failure(UpdateError("network down"))),
        targetURL: target,
        store: PreferenceStore.ephemeral()
    )
    await failing.check(now: now)?.value
    #expect(failing.status == "Update failed")
    #expect(failing.detail == "network down")
}

@MainActor @Test func menuSectionsAndStatusIconSpecSharePresentation() {
    let claude = DesktopAccount(
        provider: DummyProvider(id: "claude", name: "Claude", glyph: "C"),
        name: "Claude",
        glyph: "C",
        email: "dev@example.com",
        account: "acc-1",
        directories: ["/tmp/.claude"]
    )
    let codex = DesktopAccount(
        provider: DummyProvider(id: "codex", name: "Codex", glyph: "X"),
        name: "Codex",
        glyph: "X",
        email: nil,
        account: nil,
        directories: []
    )
    let engine = Engine(providers: [claude, codex], cacheFile: nil)
    let snap = Snapshot(
        limits: [
            Limit(kind: .session, label: "Session", percent: 53, resetsAt: now.addingTimeInterval(3600), windowSeconds: 5 * 3600),
            Limit(kind: .weekly, label: "Weekly", percent: 40, resetsAt: now.addingTimeInterval(86400 * 5), windowSeconds: 7 * 86400),
        ],
        plan: "Max",
        fetchedAt: now.addingTimeInterval(-15)
    )
    engine.apply(.success(snap), to: claude, now: now)
    engine.apply(.failure(FetchFailure("Not signed in")), to: codex, now: now)

    let sections = MenuSection.build(engine: engine, now: now)
    #expect(sections.count == 2)
    #expect(sections[0].name == "Claude")
    #expect(sections[0].plan == "Max")
    #expect(sections[0].email == "dev@example.com")
    #expect(sections[0].freshness == .age(since: now.addingTimeInterval(-15)))
    #expect(!sections[0].stale)
    #expect(!sections[0].detailIsProblem)
    #expect(sections[0].limits.count == 2)

    #expect(sections[1].name == "Codex")
    #expect(sections[1].freshness == .text("No data"))
    #expect(sections[1].stale)
    #expect(sections[1].detailIsProblem)
    #expect(sections[1].notice?.hasPrefix("Not signed in") == true)

    // Unsigned-in Codex is excluded from the status icon once Claude has numbers.
    let spec = StatusIconSpec.make(engine: engine, chrome: MenuChrome(), now: now)
    #expect(spec.rows.count == 1)
    #expect(spec.rows[0].glyph == "C")
    #expect(spec.rows[0].weekly?.label == "Weekly")

    let tip = spec.tooltipSummary()
    #expect(tip == "Claude: 53%, Weekly 40%")
    #expect(!tip.contains("·"))
    #expect(!tip.contains("•"))
    #expect(tip.count <= 127)

    let remainingSpec = StatusIconSpec.make(engine: engine, chrome: MenuChrome(showRemaining: true), now: now)
    #expect(remainingSpec.tooltipSummary() == "Claude: 47% left, Weekly 60% left")
    #expect(remainingSpec.accessibilitySummary().contains("47% left"))
}

@Test func desktopAccountDisplayHelpers() {
    let service = appServices[0] // Claude
    let withEmail = DesktopAccount(
        provider: DummyProvider(id: "claude", name: "Claude", glyph: "C"),
        name: "Claude",
        glyph: "C",
        email: "alice@example.com",
        directories: ["/tmp/custom-claude"]
    )
    #expect(withEmail.displayTitle == "alice@example.com")
    #expect(withEmail.displaySubtitle(for: service) == "/tmp/custom-claude")
    #expect(!withEmail.isManaged)

    let noDirs = DesktopAccount(
        provider: DummyProvider(id: "antigravity", name: "Antigravity", glyph: "G"),
        name: "Antigravity",
        glyph: "G",
        email: nil,
        directories: []
    )
    #expect(noDirs.displayTitle == "Antigravity")
    #expect(noDirs.displaySubtitle(for: appServices[2]) == "Antigravity CLI")
}
