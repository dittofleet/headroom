import Foundation

/// Google's Antigravity usage, as the Antigravity CLI's own `/usage` reports
/// it. `HeadroomBorrow` runs the CLI for it.
public struct AntigravityProvider: Sendable {
    public let id = "antigravity"
    public let name = "Antigravity"
    public let glyph = "G"
    public let usageURL: URL? = nil

    public init() {}

    static let windows: [String: (label: String, seconds: Double, kind: Limit.Kind)] = [
        "5h": ("Session", 5 * 3600, .session),
        "weekly": ("Weekly", 7 * 86400, .weekly),
    ]

    /// `agy -p /usage --output-format json`: groups of models that share a
    /// 5-hour and a weekly limit, such as "Gemini Models" and "Claude and GPT
    /// models".
    public static func parse(_ data: Data, now: Date) -> Snapshot? {
        guard let command = Parse.object(data)?["command"] as? [String: Any],
              let usage = command["data"] as? [String: Any]
        else { return nil }
        var limits: [Limit] = []
        for case let group as [String: Any] in usage["groups"] as? [Any] ?? [] {
            let name = (group["name"] as? String ?? "")
                .replacingOccurrences(of: #"\s+models$"#, with: "", options: [.regularExpression, .caseInsensitive])
            var groupLimits: [Limit] = []
            for case let bucket as [String: Any] in group["buckets"] as? [Any] ?? [] {
                guard let remaining = Parse.number(bucket["remaining_fraction"]) else { continue }
                let id = bucket["window"] as? String ?? ""
                let window = windows[id]
                let label = [name, window?.label ?? Format.title(id)].filter { !$0.isEmpty }.joined(separator: " ")
                // Gemini's are what the account leads with, and what Stacked
                // shows. The other groups' limits stand apart.
                let isGemini = (bucket["id"] as? String)?.hasPrefix("gemini-") ?? false
                groupLimits.append(Limit(kind: isGemini ? window?.kind ?? .other : .other, label: label, percent: (1 - remaining) * 100, resetsAt: Parse.isoDate(bucket["reset_time"]), windowSeconds: window?.seconds))
            }
            // The session first, as for the other providers.
            limits += groupLimits.sorted { ($0.windowSeconds ?? .infinity) < ($1.windowSeconds ?? .infinity) }
        }
        return limits.isEmpty ? nil : Snapshot(limits: limits, plan: nil, fetchedAt: now)
    }
}
