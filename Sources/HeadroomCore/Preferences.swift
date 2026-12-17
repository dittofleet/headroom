import Foundation

/// Cross-platform preference storage: `UserDefaults.standard` on Apple
/// platforms, and a JSON file beside `state.json` elsewhere. The file is read
/// every time, so edits made by hand while the app runs are picked up.
public final class PreferenceStore: @unchecked Sendable {
    private enum Backend {
        case defaults
        case file(URL)
        case memory([String: Any])
    }

    public static let shared: PreferenceStore = {
        #if canImport(Darwin)
        return PreferenceStore(.defaults)
        #else
        guard let cacheFile = Engine.defaultCacheFile else { return .ephemeral() }
        return .fileBacked(at: cacheFile.deletingLastPathComponent().appendingPathComponent("preferences.json"))
        #endif
    }()

    private let lock = NSLock()
    private var backend: Backend

    private init(_ backend: Backend) {
        self.backend = backend
    }

    /// An isolated in-memory store for tests, leaving user preferences untouched.
    package static func ephemeral() -> PreferenceStore {
        PreferenceStore(.memory([:]))
    }

    package static func fileBacked(at url: URL) -> PreferenceStore {
        PreferenceStore(.file(url))
    }

    /// Nil when there is a file but it can't be read, as after a typo.
    private static func read(_ file: URL) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func value(_ key: String) -> Any? {
        lock.lock(); defer { lock.unlock() }
        switch backend {
        case .defaults: return UserDefaults.standard.object(forKey: key)
        case .file(let url): return Self.read(url)?[key]
        case .memory(let values): return values[key]
        }
    }

    private func store(_ value: Any, _ key: String) {
        lock.lock(); defer { lock.unlock() }
        switch backend {
        case .defaults:
            UserDefaults.standard.set(value, forKey: key)
        case .file(let url):
            // Saving over a file that can't be read would lose the rest of it.
            guard var values = Self.read(url) else { return }
            values[key] = value
            guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]) else { return }
            try? AtomicFile.write(data, to: url)
        case .memory(var values):
            values[key] = value
            backend = .memory(values)
        }
    }

    public func bool(forKey key: String, default defaultValue: Bool) -> Bool { value(key) as? Bool ?? defaultValue }
    public func stringArray(forKey key: String) -> [String] { value(key) as? [String] ?? [] }
    public func stringDictionary(forKey key: String) -> [String: String] { value(key) as? [String: String] ?? [:] }
    public func double(forKey key: String) -> Double? {
        let stored = value(key)
        return stored as? Double ?? (stored as? NSNumber)?.doubleValue
    }

    public func set(_ value: Bool, forKey key: String) { store(value, key) }
    public func set(_ value: [String], forKey key: String) { store(value, key) }
    public func set(_ value: [String: String], forKey key: String) { store(value, key) }
    public func set(_ value: Double, forKey key: String) { store(value, key) }
}
