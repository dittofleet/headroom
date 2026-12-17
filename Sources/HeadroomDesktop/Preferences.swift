import Foundation
import HeadroomCore

/// The menu bar / tray choice that leaves an account out of the icon.
/// It stays in the menu.
public let hiddenChoice = "Hidden"

/// Desktop app preferences shared by macOS and Windows.
public enum Preferences {
    private static let store = PreferenceStore.shared

    /// The pace tick on each bar.
    public static var showPace: Bool {
        get { store.bool(forKey: "showPace", default: true) }
        set { store.set(newValue, forKey: "showPace") }
    }

    /// The percentages in the menu bar icon.
    public static var showNumbers: Bool {
        get { store.bool(forKey: "showNumbers", default: true) }
        set { store.set(newValue, forKey: "showNumbers") }
    }

    /// Counting down what is left. Off unless switched on.
    public static var showRemaining: Bool {
        get { store.bool(forKey: "showRemaining", default: false) }
        set { store.set(newValue, forKey: "showRemaining") }
    }

    /// The label of the limit each account shows in the menu bar / tray icon,
    /// by account id, `stackedChoice`, or `hiddenChoice`. An account without
    /// one is Stacked.
    public static var menuBarLimits: [String: String] {
        get { store.stringDictionary(forKey: "menuBarLimits") }
        set { store.set(newValue, forKey: "menuBarLimits") }
    }

    /// Other CLI directories, by the account id each is shown as. Under the
    /// key from when they were only Claude Code's.
    public static var directories: [String: String] {
        get { store.stringDictionary(forKey: "claudeDirectories") }
        set { store.set(newValue, forKey: "claudeDirectories") }
    }

    /// CLI directories removed in Settings, which finding them in
    /// the home folder doesn't add back.
    public static var removedDirectories: [String] {
        get { store.stringArray(forKey: "removedClaudeDirectories") }
        set { store.set(newValue, forKey: "removedClaudeDirectories") }
    }

    /// Replaces the current user's home directory prefix with `~` for display.
    public static func abbreviateHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        #if os(Windows)
        let match = normalized.lowercased() == home.lowercased()
            || normalized.lowercased().hasPrefix(home.lowercased() + "/")
            || normalized.lowercased().hasPrefix(home.lowercased() + "\\")
        #else
        let match = normalized == home || normalized.hasPrefix(home + "/")
        #endif
        guard match else { return path }
        let suffix = String(normalized.dropFirst(home.count))
        return suffix.isEmpty ? "~" : "~" + suffix
    }
}
