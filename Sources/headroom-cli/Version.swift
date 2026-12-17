import Foundation
#if os(Windows)
import HeadroomWin
#endif

#if os(Linux)
/// The release's tag, which the release workflow writes in here. A build from
/// source is "dev", which doesn't update itself.
let version = "dev"
#elseif os(Windows)
let version = windowsAppVersion
#else
/// The app the command is part of, from Contents/MacOS/headroom-cli. Not
/// argv[0], which is just "headroom" when found through the PATH.
let app = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// The app's: the command has no Info.plist of its own.
var version: String {
    NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String ?? "dev"
}
#endif
