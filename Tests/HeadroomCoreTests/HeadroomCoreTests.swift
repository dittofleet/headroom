import Foundation
import Testing
#if os(Windows)
import WinSDK
#endif
@testable import HeadroomCore

private let now = Date(timeIntervalSince1970: 1_789_873_000)

@Test func claudeParsesLimitsArray() throws {
    let json = """
    {"five_hour": {"utilization": 47.0, "resets_at": "2026-09-20T04:40:00.887823+00:00"},
     "limits": [
      {"kind": "session", "group": "session", "percent": 47, "resets_at": "2026-09-20T04:40:00.887823+00:00", "scope": null},
      {"kind": "weekly_all", "group": "weekly", "percent": 49, "resets_at": "2026-09-25T10:00:00.887843+00:00", "scope": null},
      {"kind": "weekly_scoped", "group": "weekly", "percent": 63, "resets_at": "2026-09-25T10:00:00.888017+00:00",
       "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null}},
      {"kind": "session", "percent": true}
     ]}
    """
    let snapshot = try #require(ClaudeProvider.parse(Data(json.utf8), now: now))
    #expect(snapshot.limits.map(\.label) == ["Session", "Weekly", "Fable Weekly"])
    #expect(snapshot.limits.map(\.percent) == [47, 49, 63])
    #expect(snapshot.limits.map(\.kind) == [.session, .weekly, .scopedWeekly])
    #expect(snapshot.limits[0].resetsAt == Date(timeIntervalSince1970: 1_789_879_200))
    #expect(snapshot.limits[0].windowSeconds == 18000)
}

@Test func claudeFallsBackToLegacyShape() throws {
    let json = """
    {"five_hour": {"utilization": 12.5, "resets_at": null},
     "seven_day": {"utilization": 30, "resets_at": "2026-09-25T10:00:00Z"},
     "seven_day_opus": null}
    """
    let snapshot = try #require(ClaudeProvider.parse(Data(json.utf8), now: now))
    #expect(snapshot.limits.map(\.label) == ["Session", "Weekly"])
    #expect(snapshot.limits[0].resetsAt == nil)
}

@Test func garbageIsRejected() {
    #expect(ClaudeProvider.parse(Data("<html>".utf8), now: now) == nil)
    #expect(ClaudeProvider.parse(Data("{}".utf8), now: now) == nil)
    #expect(CodexProvider.parse(Data("[]".utf8), now: now) == nil)
    #expect(CodexProvider.parse(Data(#"{"rate_limit": null}"#.utf8), now: now) == nil)
}

@Test func codexParsesWindows() throws {
    let json = """
    {"plan_type": "plus",
     "rate_limit": {"allowed": true,
       "primary_window": {"used_percent": 69, "limit_window_seconds": 18000, "reset_at": 1789880284},
       "secondary_window": {"used_percent": 40, "limit_window_seconds": 604800, "reset_at": 1789925529}},
     "code_review_rate_limit": {"primary_window": {"used_percent": 5, "limit_window_seconds": 604800, "reset_at": 1789925529}, "secondary_window": null},
     "additional_rate_limits": null}
    """
    let snapshot = try #require(CodexProvider.parse(Data(json.utf8), now: now))
    #expect(snapshot.plan == "Plus")
    #expect(snapshot.limits.map(\.label) == ["Session", "Weekly", "Code review Weekly"])
    #expect(snapshot.limits.map(\.kind) == [.session, .weekly, .other])
    #expect(snapshot.limits[1].resetsAt == Date(timeIntervalSince1970: 1_789_925_529))
}

@Test func antigravityParsesGroups() throws {
    let json = """
    {"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
      {"name": "Gemini Models", "buckets": [
        {"id": "gemini-weekly", "window": "weekly", "reset_time": "2026-12-01T04:39:56Z", "remaining_fraction": 0.75},
        {"id": "gemini-5h", "window": "5h", "reset_time": "2026-11-24T09:39:56.123Z", "remaining_fraction": 0.1}]},
      {"name": "Claude and GPT models", "buckets": [
        {"id": "3p-5h", "window": "5h", "reset_time": "1970-01-01T00:00:00Z", "remaining_fraction": 1},
        {"id": "3p-daily", "window": "daily", "disabled": true}]}]}}}
    """
    let snapshot = try #require(AntigravityProvider.parse(Data(json.utf8), now: now))
    #expect(snapshot.limits.map(\.label) == ["Gemini Session", "Gemini Weekly", "Claude and GPT Session"])
    #expect(snapshot.limits.map(\.percent) == [90, 25, 0])
    #expect(snapshot.limits.map(\.kind) == [.session, .weekly, .other])
    // Stacked is Gemini's session over Gemini's weekly.
    let stacked = try #require(snapshot.stacked(at: now))
    #expect(stacked.top == snapshot.limits[0] && stacked.bottom == snapshot.limits[1] && !stacked.replacesWeekly)
    #expect(snapshot.limits[0].windowSeconds == 5 * 3600 && snapshot.limits[1].windowSeconds == 7 * 86400)
    #expect(snapshot.limits[0].resetsAt == Parse.isoDate("2026-11-24T09:39:56Z"))
    // An unused window's reset is the epoch.
    #expect(snapshot.limits[2].resetsAt == nil)
    #expect(AntigravityProvider.parse(Data(#"{"command": {"data": {"groups": []}}}"#.utf8), now: now) == nil)
    #expect(AntigravityProvider.parse(Data(#"{"status": "ERROR", "error": "authentication failed or timed out"}"#.utf8), now: now) == nil)
}

@Test func planNames() {
    #expect(ClaudeProvider.planName("max", tier: "default_claude_max_20x") == "Ultra")
    #expect(ClaudeProvider.planName("max", tier: "default_claude_max_5x") == "Max")
    #expect(ClaudeProvider.planName("max", tier: nil) == "Max")
    #expect(ClaudeProvider.planName("team", tier: "default_claude_max_5x") == "Team Premium")
    #expect(ClaudeProvider.planName("enterprise", tier: "whatever") == "Enterprise")
    #expect(ClaudeProvider.planName("", tier: nil) == nil)
    #expect(CodexProvider.planName("self_serve_business_prolite") == "Business Pro Lite")
    #expect(CodexProvider.planName("prolite") == "Pro Lite")
    #expect(CodexProvider.planName("ent26") == "Enterprise")
    #expect(CodexProvider.planName("edu_plus") == "Edu Plus")
    #expect(CodexProvider.planName("some_NEW_plan_4o") == "Some New Plan 4o")
    #expect(CodexProvider.planName("unknown") == nil)
}

@Test func claudeProfilePlan() {
    func plan(_ organization: String) -> String? {
        ClaudeProvider.parseProfile(Data(#"{"organization": \#(organization)}"#.utf8))
    }
    #expect(plan(#"{"organization_type": "claude_max", "rate_limit_tier": "default_claude_max_20x"}"#) == "Ultra")
    #expect(plan(#"{"organization_type": "claude_pro", "rate_limit_tier": "default_claude_ai"}"#) == "Pro")
    #expect(plan(#"{"organization_type": "claude_team", "rate_limit_tier": "default_claude_max_5x"}"#) == "Team Premium")
    #expect(plan(#"{"organization_type": "claude_enterprise"}"#) == "Enterprise")
    #expect(plan(#"{"organization_type": "claude_free"}"#) == "Free")
    #expect(plan(#"{"organization_type": "api", "rate_limit_tier": "auto_prepaid_tier_1"}"#) == nil)
    #expect(ClaudeProvider.parseProfile(Data(#"{"account": {}}"#.utf8)) == nil)
}

@Test func claudeRenewalResponse() throws {
    let renewal = try #require(ClaudeProvider.parseRenewal(Data(
        #"{"token_type": "Bearer", "access_token": "new", "expires_in": 28800, "refresh_token": "", "refresh_token_expires_in": 2592000, "scope": "user:inference user:profile"}"#.utf8), now: now))
    #expect(renewal.token == "new")
    #expect(renewal.refreshToken == nil, "an empty refresh token means the old one stays")
    #expect(renewal.expiresAt == now.addingTimeInterval(28800))
    #expect(renewal.refreshTokenExpiresAt == now.addingTimeInterval(2_592_000))
    #expect(renewal.scopes == ["user:inference", "user:profile"])
    #expect(ClaudeProvider.parseRenewal(Data(#"{"error": "invalid_grant"}"#.utf8), now: now) == nil)
}

@Test func booleansAreNotNumbers() throws {
    let parsed = try #require(Parse.object(Data(#"{"zero": 0, "one": 1, "half": 0.5, "big": 1789891084074, "yes": true, "no": false}"#.utf8)))
    #expect(Parse.number(parsed["zero"]) == 0 && Parse.number(parsed["one"]) == 1)
    #expect(Parse.number(parsed["half"]) == 0.5 && Parse.number(parsed["big"]) == 1_789_891_084_074)
    #expect(Parse.number(parsed["yes"]) == nil && Parse.number(parsed["no"]) == nil)
    #expect(Parse.epochDate(true) == nil)
    #expect(Parse.number(false) == nil)
}

@Test func snapshotStalenessAndExpiry() {
    let soon = Limit(kind: .session, label: "Session", percent: 1, resetsAt: now.addingTimeInterval(100), windowSeconds: nil)
    let past = Limit(kind: .weekly, label: "Weekly", percent: 1, resetsAt: now.addingTimeInterval(-5), windowSeconds: nil)
    let snapshot = Snapshot(limits: [past, soon], plan: nil, fetchedAt: now)
    #expect(snapshot.expiresAt == now.addingTimeInterval(100))
    #expect(!snapshot.isStale(at: now.addingTimeInterval(19 * 60)))
    #expect(snapshot.isStale(at: now.addingTimeInterval(21 * 60)))
}

@Test func limitRollsOverAfterReset() {
    let limit = Limit(kind: .session, label: "Session", percent: 80, resetsAt: now.addingTimeInterval(3600), windowSeconds: 18000)
    #expect(limit.percent(at: now) == 80)
    #expect(limit.percent(at: now.addingTimeInterval(3601)) == 0)
    #expect(limit.elapsedFraction(at: now) == 0.8)
    #expect(limit.elapsedFraction(at: now.addingTimeInterval(3601)) == nil)
}

@Test func headlineIsAlwaysTheSession() {
    let session = Limit(kind: .session, label: "Session", percent: 20, resetsAt: nil, windowSeconds: nil)
    let weekly = Limit(kind: .weekly, label: "Weekly", percent: 95, resetsAt: nil, windowSeconds: nil)
    #expect(Snapshot(limits: [session, weekly], plan: nil, fetchedAt: now).headline(at: now) == session)
    #expect(Snapshot(limits: [weekly], plan: nil, fetchedAt: now).headline(at: now) == weekly)
}

@Test func headlineFollowsTheChosenLimit() {
    let session = Limit(kind: .session, label: "Session", percent: 20, resetsAt: nil, windowSeconds: nil)
    let weekly = Limit(kind: .weekly, label: "Weekly", percent: 40, resetsAt: nil, windowSeconds: nil)
    let scoped = Limit(kind: .scopedWeekly, label: "Fable Weekly", percent: 95, resetsAt: nil, windowSeconds: nil)
    let snapshot = Snapshot(limits: [session, weekly, scoped], plan: nil, fetchedAt: now)
    #expect(snapshot.headline(at: now, preferring: "Weekly") == weekly)
    #expect(snapshot.headline(at: now, preferring: "Fable Weekly") == scoped)
    // A choice the provider no longer reports falls back to the session.
    #expect(snapshot.headline(at: now, preferring: "Opus Weekly") == session)
    // Without a session either, it is the fullest window.
    let noSession = Snapshot(limits: [weekly, scoped], plan: nil, fetchedAt: now)
    #expect(noSession.headline(at: now, preferring: "Opus Weekly") == scoped)
}

@Test func stackedLanes() {
    let session = Limit(kind: .session, label: "Session", percent: 20, resetsAt: nil, windowSeconds: nil)
    let weekly = Limit(kind: .weekly, label: "Weekly", percent: 40, resetsAt: nil, windowSeconds: nil)
    let fable = Limit(kind: .scopedWeekly, label: "Fable Weekly", percent: 95, resetsAt: nil, windowSeconds: nil)
    let calmFable = Limit(kind: .scopedWeekly, label: "Fable Weekly", percent: 10, resetsAt: nil, windowSeconds: nil)
    let tiedFable = Limit(kind: .scopedWeekly, label: "Fable Weekly", percent: 40, resetsAt: nil, windowSeconds: nil)
    func lanes(_ limits: [Limit]) -> [Limit]? {
        Snapshot(limits: limits, plan: nil, fetchedAt: now).stacked(at: now).map { [$0.top, $0.bottom] }
    }
    func dotted(_ limits: [Limit]) -> Bool? {
        Snapshot(limits: limits, plan: nil, fetchedAt: now).stacked(at: now)?.replacesWeekly
    }
    // The session over the weekly, unless Fable's is fuller.
    #expect(lanes([session, weekly, calmFable]) == [session, weekly])
    #expect(lanes([session, weekly, tiedFable]) == [session, weekly])
    #expect(lanes([session, weekly, fable]) == [session, fable])
    #expect(lanes([session, fable]) == [session, fable])
    // Dotted only where Fable's takes the weekly's place.
    #expect(dotted([session, weekly, calmFable]) == false)
    #expect(dotted([session, weekly, fable]) == true)
    #expect(dotted([weekly, fable]) == false)
    // Without a session: the weekly over Fable's, however full each is.
    #expect(lanes([weekly, fable]) == [weekly, fable])
    #expect(lanes([weekly, calmFable]) == [weekly, calmFable])
    let noSession = Snapshot(limits: [fable, weekly], plan: nil, fetchedAt: now)
    #expect(noSession.headline(at: now, preferring: stackedChoice) == weekly)
    // Nothing to stack.
    #expect(lanes([session]) == nil)
    #expect(lanes([weekly]) == nil)
    #expect(Snapshot(limits: [session], plan: nil, fetchedAt: now).shownChoice(stackedChoice, at: now) == "Session")
    // Stacked is the default.
    #expect(Snapshot(limits: [session, weekly], plan: nil, fetchedAt: now).shownChoice(nil, at: now) == stackedChoice)
    #expect(noSession.headline(at: now) == weekly)
}

@Test func formatting() {
    #expect(Format.duration(59) == "now")
    #expect(Format.duration(44 * 60) == "44m")
    #expect(Format.duration(3600) == "1h")
    #expect(Format.duration(6240) == "1h 44m")
    #expect(Format.duration(5 * 86400 + 7 * 3600 + 120) == "5d 7h")
    #expect(Format.percent(99.9) == "99%")
    #expect(Format.percent(99.9, remaining: true) == "1%")
    #expect(Format.percent(100, remaining: true) == "0%")
    #expect(Format.percent(0, remaining: true) == "100%")
    #expect(Format.fill(30, remaining: false) == 30)
    #expect(Format.fill(30, remaining: true) == 70)
    // No number is an empty bar either way, never a full one.
    #expect(Format.fill(nil, remaining: true) == 0)
    #expect(Format.age(now.addingTimeInterval(-12.7), now: now) == "12s ago")
    #expect(Format.age(now.addingTimeInterval(-59.9), now: now) == "59s ago")
    #expect(Format.age(now.addingTimeInterval(-60), now: now) == "1m ago")
    #expect(Format.age(now.addingTimeInterval(-90), now: now) == "1m ago")
    #expect(Format.age(now.addingTimeInterval(5), now: now) == "0s ago")

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let locale = Locale(identifier: "en_US")
    #expect(Format.reset(now.addingTimeInterval(6240), now: now, calendar: calendar, locale: locale).hasPrefix("Resets "))
    #expect(Format.reset(now.addingTimeInterval(5 * 86400), now: now, calendar: calendar, locale: locale).hasPrefix("Resets Thu"))
    #expect(Format.countdown(now.addingTimeInterval(6240), now: now) == "in 1h 44m")
    #expect(Format.countdown(now, now: now) == nil)
    #expect(Format.countdown(nil, now: now) == nil)
    #expect(Format.reset(nil, now: now) == "No active window")
}

@Test func noticePutsTheRetryOnItsOwnLine() {
    var state = ProviderState()
    #expect(state.notice(at: now) == nil)
    state.lastError = "Offline"
    #expect(state.notice(at: now) == "Offline")
    state.nextFetchAt = now.addingTimeInterval(90)
    #expect(state.notice(at: now) == "Offline\nRetrying in 1m")
}

private struct StubProvider: Provider {
    var id = "stub", name = "Stub", glyph = "S"
    let usageURL = URL(string: "https://example.com")
    var account: String? = nil
    func fetch() async -> Result<Snapshot, FetchFailure> { .failure(FetchFailure("unused")) }
}

@MainActor @Test func enginesSharingACacheKeepEachOthersState() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-test-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let claude = StubProvider(id: "claude"), codex = StubProvider(id: "codex")
    // Two processes, as the iOS app and its widgets, both started before either fetched.
    let app = Engine(providers: [claude, codex], cacheFile: file)
    let widget = Engine(providers: [claude, codex], cacheFile: file)
    widget.apply(.failure(FetchFailure("Rate limited", retryAfter: 600)), to: codex, now: now)
    let snapshot = Snapshot(limits: [Limit(kind: .session, label: "Session", percent: 10, resetsAt: nil, windowSeconds: nil)], plan: nil, fetchedAt: now)
    app.apply(.success(snapshot), to: claude, now: now)
    // The app's save kept the widget's cooldown for Codex.
    let reread = Engine(providers: [claude, codex], cacheFile: file)
    #expect(reread.state(claude).snapshot == snapshot)
    #expect(reread.state(codex).throttledUntil == now.addingTimeInterval(600))
}

@MainActor @Test func clearingKeepsAServerCooldown() {
    let provider = StubProvider()
    let engine = Engine(providers: [provider], cacheFile: nil)
    let snapshot = Snapshot(limits: [Limit(kind: .session, label: "Session", percent: 10, resetsAt: nil, windowSeconds: nil)], plan: nil, fetchedAt: now)
    engine.apply(.success(snapshot), to: provider, now: now)
    engine.apply(.failure(FetchFailure("Rate limited", retryAfter: 600)), to: provider, now: now)
    engine.clear(provider)
    #expect(engine.state(provider).snapshot == nil)
    #expect(!engine.isDue(provider, manual: true, now: now.addingTimeInterval(300)))
    #expect(engine.isDue(provider, manual: true, now: now.addingTimeInterval(601)))

    // Switching to another account can drop the old account's cooldown too.
    engine.clear(provider, keepCooldown: false)
    #expect(engine.isDue(provider, manual: false, now: now))
}

@MainActor @Test func engineDropsCachedStateWhenAccountChanges() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-account-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let snapshot = Snapshot(limits: [Limit(kind: .session, label: "Session", percent: 42, resetsAt: nil, windowSeconds: nil)], plan: "Ultra", fetchedAt: now)

    let first = StubProvider(id: "claude", account: "user1/org1")
    let initial = Engine(providers: [first], cacheFile: file)
    initial.apply(.success(snapshot), to: first, now: now)
    initial.apply(.failure(FetchFailure("Rate limited", retryAfter: 600)), to: first, now: now)
    #expect(initial.state(first).account == "user1/org1")

    // Same account keeps its snapshot and cooldown across restarts.
    let same = Engine(providers: [first], cacheFile: file)
    #expect(same.state(first).snapshot == snapshot)
    #expect(!same.isDue(first, manual: true, now: now.addingTimeInterval(300)))

    // Switching to a different account drops both the old snapshot and cooldown.
    let second = StubProvider(id: "claude", account: "user2/org2")
    let switched = Engine(providers: [second], cacheFile: file)
    #expect(switched.state(second).snapshot == nil)
    #expect(switched.state(second).lastError == nil)
    #expect(switched.state(second).account == "user2/org2")
    #expect(switched.isDue(second, manual: false, now: now))

    // An unknown login, as when logged out or caught mid-write, keeps the
    // numbers and who they belong to.
    switched.apply(.success(snapshot), to: second, now: now)
    let unknown = StubProvider(id: "claude", account: nil)
    let signedOut = Engine(providers: [unknown], cacheFile: file)
    signedOut.apply(.failure(FetchFailure("Not signed in to Claude Code")), to: unknown, now: now)
    #expect(signedOut.state(unknown).snapshot == snapshot)
    #expect(signedOut.state(unknown).account == "user2/org2")
    #expect(!signedOut.isDue(unknown, manual: false, now: now.addingTimeInterval(30)))

    // Logging in to another account after that drops the backoff at once.
    let signedBackIn = Engine(providers: [first], cacheFile: file)
    #expect(signedBackIn.state(first).lastError == nil)
    #expect(signedBackIn.isDue(first, manual: false, now: now.addingTimeInterval(30)))
}

@MainActor @Test func engineDropsStateWhenALoginChangesWhileRunning() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-account-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let snapshot = Snapshot(limits: [], plan: nil, fetchedAt: now)
    let first = StubProvider(id: "claude", account: "user1/org1")
    let other = StubProvider(id: "codex", account: "user3")
    let engine = Engine(providers: [first, other], cacheFile: file)
    engine.apply(.success(snapshot), to: first, now: now)
    engine.apply(.success(snapshot), to: other, now: now)
    engine.apply(.failure(FetchFailure("Rate limited", retryAfter: 600)), to: first, now: now)

    // The same login set again keeps its numbers.
    engine.providers = [first, other]
    #expect(engine.state(first).snapshot == snapshot)

    // Another account drops its numbers and cooldown, and only its own.
    let second = StubProvider(id: "claude", account: "user2/org2")
    engine.providers = [second, other]
    #expect(engine.state(second).snapshot == nil)
    #expect(engine.isDue(second, manual: true, now: now))
    #expect(engine.state(other).snapshot == snapshot)
}

/// A fetch that waits until let go, and notes whether it was cancelled.
private struct GatedProvider: Provider {
    var id = "gated", name = "Gated", glyph = "G"
    let usageURL = URL(string: "https://example.com")
    let gate = Gate()

    func fetch() async -> Result<Snapshot, FetchFailure> {
        await gate.wait()
        await gate.finish(cancelled: Task.isCancelled)
        return .success(Snapshot(limits: [], plan: nil, fetchedAt: now))
    }

    actor Gate {
        private var waiter: CheckedContinuation<Void, Never>?
        private(set) var started = false
        /// Nil until the fetch has finished.
        private(set) var cancelled: Bool?

        func wait() async {
            started = true
            await withCheckedContinuation { waiter = $0 }
        }

        func open() {
            waiter?.resume()
            waiter = nil
        }

        func finish(cancelled: Bool) {
            self.cancelled = cancelled
        }
    }
}

/// A fetch can be partway through rotating a refresh token, so clearing
/// lets it finish and only drops what it brings back.
@MainActor @Test func clearingDropsAFetchUnderWayWithoutCancellingIt() async throws {
    let provider = GatedProvider()
    let engine = Engine(providers: [provider], cacheFile: nil)
    engine.refresh(now: now)
    while await !provider.gate.started { await Task.yield() }
    engine.clear(provider)
    await provider.gate.open()
    while await provider.gate.cancelled == nil { await Task.yield() }
    #expect(await provider.gate.cancelled == false)
    try await Task.sleep(nanoseconds: 50_000_000)
    #expect(engine.state(provider).snapshot == nil)
}

/// Counts its fetches, each of which takes a moment so that callers overlap.
private struct CountingProvider: Provider {
    var id = "counting", name = "Counting", glyph = "C"
    let usageURL = URL(string: "https://example.com")
    let fetches = Counter()

    func fetch() async -> Result<Snapshot, FetchFailure> {
        await fetches.increment()
        try? await Task.sleep(nanoseconds: 100_000_000)
        return .success(Snapshot(limits: [], plan: nil, fetchedAt: Date()))
    }

    actor Counter {
        private(set) var count = 0
        func increment() { count += 1 }
    }
}

/// The `headroom` command on Linux, called by several agents at once.
@MainActor @Test func lockedRefreshesFetchOnceBetweenThem() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("state.json"), lock = dir.appendingPathComponent("counting.lock")
    let provider = CountingProvider()
    func call() async { await Engine(providers: [provider], cacheFile: file).refreshAndWait(lockedBy: lock) }

    await withTaskGroup(of: Void.self) { group in
        for _ in 0..<3 { group.addTask { await call() } }
    }
    #expect(await provider.fetches.count == 1)
    #expect(Engine.savedStates(at: file)[provider.id]?.snapshot != nil)
    // Until they are due, the saved numbers are all a call gets.
    await call()
    #expect(await provider.fetches.count == 1)
}

@MainActor @Test func engineHonorsCooldownsAndKeepsLastGoodData() {
    let provider = StubProvider()
    let engine = Engine(providers: [provider], cacheFile: nil)
    #expect(engine.isDue(provider, manual: false, now: now))

    let snapshot = Snapshot(limits: [Limit(kind: .session, label: "Session", percent: 10, resetsAt: now.addingTimeInterval(600), windowSeconds: 18000)], plan: nil, fetchedAt: now)
    engine.apply(.success(snapshot), to: provider, now: now)
    #expect(!engine.isDue(provider, manual: false, now: now.addingTimeInterval(60)))
    #expect(engine.isDue(provider, manual: true, now: now.addingTimeInterval(60)))
    #expect(engine.isDue(provider, manual: false, now: now.addingTimeInterval(301)))

    // A 429 blocks even manual refreshes, caps absurd cooldowns, and keeps the data.
    engine.apply(.failure(FetchFailure("Rate limited", retryAfter: 99999)), to: provider, now: now)
    #expect(!engine.isDue(provider, manual: true, now: now.addingTimeInterval(3599)))
    #expect(engine.isDue(provider, manual: true, now: now.addingTimeInterval(3601)))
    #expect(engine.state(provider).snapshot == snapshot)
    #expect(engine.state(provider).lastError == "Rate limited")
}

@Test func providerStateLoadsFromOtherVersions() throws {
    let old = #"{"claude": {"nextFetchAt": 5, "throttledUntil": 9, "someFutureKey": true}, "codex": {}}"#
    let states = try JSONDecoder().decode([String: ProviderState].self, from: Data(old.utf8))
    #expect(states["claude"]?.throttledUntil == Date(timeIntervalSinceReferenceDate: 9))
    #expect(states["codex"]?.nextFetchAt == .distantPast)

    var state = ProviderState()
    state.snapshot = Snapshot(limits: [Limit(kind: .weekly, label: "Weekly", percent: 5, resetsAt: now, windowSeconds: 1)], plan: "Max", fetchedAt: now)
    state.lastError = "Offline"
    state.account = "user1/org1"
    let decoded = try JSONDecoder().decode(ProviderState.self, from: JSONEncoder().encode(state))
    #expect(decoded.snapshot == state.snapshot && decoded.lastError == "Offline" && decoded.account == "user1/org1")
    #expect(states["claude"]?.account == nil)
}

@MainActor @Test func engineNeverPollsFasterThanTheFloor() {
    let provider = StubProvider()
    let engine = Engine(providers: [provider], cacheFile: nil)
    // A reset that is always moments away, or already behind us mid-fetch.
    for offset in [5.0, -1.0] {
        let snapshot = Snapshot(limits: [Limit(kind: .other, label: "Odd", percent: 1, resetsAt: now.addingTimeInterval(offset), windowSeconds: 60)], plan: nil, fetchedAt: now.addingTimeInterval(-2))
        engine.apply(.success(snapshot), to: provider, now: now)
        #expect(!engine.isDue(provider, manual: false, now: now.addingTimeInterval(60)))
        #expect(engine.isDue(provider, manual: false, now: now.addingTimeInterval(121)))
    }
}

@MainActor @Test func engineRefetchesWhenAWindowRollsOver() {
    let provider = StubProvider()
    let engine = Engine(providers: [provider], cacheFile: nil)
    let snapshot = Snapshot(limits: [Limit(kind: .session, label: "Session", percent: 10, resetsAt: now.addingTimeInterval(200), windowSeconds: 18000)], plan: nil, fetchedAt: now)
    engine.apply(.success(snapshot), to: provider, now: now)
    #expect(!engine.isDue(provider, manual: false, now: now.addingTimeInterval(210)))
    #expect(engine.isDue(provider, manual: false, now: now.addingTimeInterval(216)))
}

@Test func reportReadsLimitsAsTheyStandNow() throws {
    var state = ProviderState()
    state.snapshot = Snapshot(limits: [
        Limit(kind: .session, label: "Session", percent: 80, resetsAt: now.addingTimeInterval(9000), windowSeconds: 18000),
        Limit(kind: .weekly, label: "Weekly", percent: 92, resetsAt: now.addingTimeInterval(-60), windowSeconds: 604800),
        Limit(kind: .other, label: "Odd", percent: 100, resetsAt: nil, windowSeconds: nil),
    ], plan: "Max", fetchedAt: now.addingTimeInterval(-30 * 60))
    state.lastError = "Offline"
    let report = UsageReport(state, now: now)

    #expect(report.stale && report.error == "Offline")
    #expect(report.limits[0].percentUsed == 80)
    // A window that reset after the fetch is empty, whatever was saved.
    #expect(report.limits[1].percentUsed == 0 && report.limits[1].resetsAt == nil)
    #expect(report.text(name: "Claude", now: now).hasPrefix("Claude (Max), checked 30m ago (stale), last refresh failed: Offline\n  Session: 80%, resets in 2h 30m"))
    // A provider the app has never fetched says so, with nothing in it.
    #expect(UsageReport(ProviderState(), now: now).text(name: "Codex", now: now) == "Codex, no numbers yet")

    let json = try #require(JSONSerialization.jsonObject(with: Data(report.json().utf8)) as? [String: Any])
    #expect(Set(json.keys) == ["plan", "checkedAt", "stale", "error", "limits"])
}

@Test func spentRefreshTokensAreRecognized() {
    func failure(_ status: Int, _ body: String) -> FetchFailure {
        FetchFailure("x", status: status, body: Data(body.utf8))
    }
    #expect(OAuthClient.isSpent(failure(401, "")))
    #expect(OAuthClient.isSpent(failure(400, #"{"error": "invalid_grant"}"#)))
    #expect(OAuthClient.isSpent(failure(400, #"{"error": {"code": "refresh_token_reused"}}"#)))
    #expect(!OAuthClient.isSpent(failure(400, #"{"error": "invalid_request"}"#)))
    #expect(!OAuthClient.isSpent(failure(500, #"{"error": "invalid_grant"}"#)))
}

@Test func formEncodingEscapesReservedCharacters() {
    #expect(HTTP.formEncoded([("a", "b c"), ("redirect_uri", "http://localhost:1/x?y=+")])
        == "a=b%20c&redirect_uri=http%3A%2F%2Flocalhost%3A1%2Fx%3Fy%3D%2B")
}

@Test func versionsParseAndOrder() throws {
    #expect(Version("v1.2.3")?.description == "v1.2.3")
    #expect(Version("1.2.3") == Version("v1.2.3"))
    for bad in ["", "dev", "v1.2", "v1.2.3.4", "v1.2.x", "v1..3", "v-1.2.3", "v1.2.3-beta", "v１.2.3", "v1.2.99999999999999999999"] {
        #expect(Version(bad) == nil, "\(bad)")
    }
    let (a, b, c) = try (#require(Version("v0.9.9")), #require(Version("v0.10.0")), #require(Version("v1.0.0")))
    #expect(a < b && b < c && !(b < a))
}

@Test func atomicFileOverwritesRepeatedly() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-atomic-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let target = dir.appendingPathComponent("nested/state.json")

    for i in 1...5 {
        let payload = Data("{\"generation\":\(i)}".utf8)
        try AtomicFile.write(payload, to: target)
        #expect(try Data(contentsOf: target) == payload)
    }

    // No temp files left behind after atomic swaps.
    let siblings = try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
    #expect(siblings == ["state.json"])
}

@Test func ephemeralPreferenceStoreRoundTripsTypes() {
    let store = PreferenceStore.ephemeral()
    #expect(store.bool(forKey: "flag", default: true) == true)
    store.set(false, forKey: "flag")
    #expect(store.bool(forKey: "flag", default: true) == false)

    store.set(["a", "b"], forKey: "arr")
    #expect(store.stringArray(forKey: "arr") == ["a", "b"])

    store.set(["claude": "Session"], forKey: "dict")
    #expect(store.stringDictionary(forKey: "dict") == ["claude": "Session"])

    store.set(1700000123.5, forKey: "ts")
    #expect(store.double(forKey: "ts") == 1700000123.5)
}

#if os(Windows)
@Test func atomicFileRetriesPastTransientOpenReader() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-atomic-retry-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let target = dir.appendingPathComponent("credentials.json")
    try AtomicFile.write(Data("old".utf8), to: target)

    // Hold a reader open briefly without FILE_SHARE_DELETE, simulating antivirus or a CLI read.
    let reader: HANDLE? = target.path.replacingOccurrences(of: "/", with: "\\").withCString(encodedAs: UTF16.self) { wide in
        CreateFileW(wide, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
    }
    #expect(reader != nil && reader != INVALID_HANDLE_VALUE)
    let rawHandle = UInt(bitPattern: reader)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {
        if let h = HANDLE(bitPattern: rawHandle) { CloseHandle(h) }
    }

    try AtomicFile.write(Data("rotated-token".utf8), to: target)
    #expect(try String(contentsOf: target, encoding: .utf8) == "rotated-token")
}

@Test func fileBackedPreferenceStoreReloadsExternalEdits() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-prefs-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("preferences.json")

    let store = PreferenceStore.fileBacked(at: file)
    store.set(true, forKey: "showPace")
    #expect(store.bool(forKey: "autoUpdate", default: true) == true)

    // Simulate a user manually editing preferences.json while the app runs.
    let edited = Data("{\"autoUpdate\": false, \"showPace\": true}\n".utf8)
    try AtomicFile.write(edited, to: file)

    #expect(store.bool(forKey: "autoUpdate", default: true) == false)

    // Saving another preference preserves the manual edit.
    store.set(1700000000.0, forKey: "lastUpdateCheck")
    #expect(store.bool(forKey: "autoUpdate", default: true) == false)

    // A typo in it doesn't cost the rest of the file.
    let typo = Data("{\"autoUpdate\": false,, \"showPace\": true}\n".utf8)
    try AtomicFile.write(typo, to: file)
    store.set(true, forKey: "showNumbers")
    #expect(try Data(contentsOf: file) == typo)
}
#endif
