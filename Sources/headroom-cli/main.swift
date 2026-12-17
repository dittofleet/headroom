import Foundation
import HeadroomCore
import HeadroomBorrow
#if os(Windows)
import HeadroomWin
#endif

// On a Mac, shipped inside Headroom.app and linked onto the PATH as
// `headroom`. It only reads what the running app last saved: fetching from
// here would spend the same small quota the app depends on. `headroom
// update` updates the app.
//
// On Linux there is no app, so it fetches itself, on the app's schedule:
// only when the saved numbers are due, and once for all the calls waiting.
// It is also installed and updated on its own, like any dittofleet CLI.
//
// On Windows, if the Headroom tray app is running, this reads what the app
// last saved without touching the quota. Otherwise it fetches on the app's
// schedule under a lock, just like Linux.

let providerIDs = allProviders.map(\.id).joined(separator: "|")

#if os(Linux)
let usage = """
    usage: headroom \(providerIDs) [--json]
           headroom update
           headroom uninstall [--yes]

    Prints your usage limits for one provider.
    Fetches them when the saved ones are over 5 minutes old.

      --json     machine-readable output, for agents and scripts
      --version  print the version
    """
#elseif os(Windows)
let usage = """
    usage: headroom \(providerIDs) [--json]
           headroom update

    Prints your usage limits for one provider.
    Reads what Headroom last saved while the app runs, or fetches under
    the 5-minute schedule when the app is not running.
    `update` installs the latest Headroom and restarts it onto it.

      --json     machine-readable output, for agents and scripts
      --version  print the version
    """
#else
let usage = """
    usage: headroom \(providerIDs) [--json]
           headroom update

    Prints your usage limits for one provider as Headroom last saw them.
    Headroom refreshes every 5 minutes while it runs. This never fetches.
    `update` installs the latest Headroom and restarts it onto it.

      --json     machine-readable output, for agents and scripts
      --version  print the version
    """
#endif

let arguments = Array(CommandLine.arguments.dropFirst())

func printError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    printError("headroom: \(message)")
    exit(code)
}

if arguments.contains("--help") || arguments.contains("-h") {
    print(usage)
    exit(0)
}

if arguments.contains("--version") {
    print(version)
    exit(0)
}

#if os(Linux)
switch arguments.first {
case "update":
    await SelfUpdate.run()
    exit(0)
case "uninstall":
    Uninstall.run(yes: arguments.contains("--yes"))
    exit(0)
case "postinstall":
    // Run by the shared dittofleet install script. There is nothing to set up.
    exit(0)
default:
    break
}
#elseif os(Windows)
if arguments.first == "update" {
    await WinAppUpdate.run()
    exit(0)
}
#else
if arguments.first == "update" {
    await AppUpdate.run()
    exit(0)
}
#endif

let names = arguments.filter { !$0.hasPrefix("-") }
if let unknown = arguments.first(where: { $0.hasPrefix("-") && $0 != "--json" }) {
    fail("unknown option \(unknown)\n\n\(usage)", code: 2)
}
guard names.count == 1, let provider = allProviders.first(where: { $0.id == names[0] }) else {
    fail(names.isEmpty ? "which provider?\n\n\(usage)" : "unknown provider \(names.joined(separator: " "))\n\n\(usage)", code: 2)
}

guard let cacheFile = Engine.defaultCacheFile else { fail("no cache folder") }
#if os(Linux)
let lock = cacheFile.deletingLastPathComponent().appendingPathComponent("fetch.lock")
await Engine(providers: [provider], cacheFile: cacheFile).refreshAndWait(lockedBy: lock)
#elseif os(Windows)
if !InstalledApp.isDesktopAppRunning() {
    if LoginPreferences.isEnabled(provider.id), LoginPreferences.usesCLICredentials(provider.id) {
        let lock = cacheFile.deletingLastPathComponent().appendingPathComponent("fetch.lock")
        await Engine(providers: [provider], cacheFile: cacheFile).refreshAndWait(lockedBy: lock)
    }
} else if !FileManager.default.fileExists(atPath: cacheFile.path) {
    fail("no usage numbers yet. Headroom is still fetching.")
}
#else
guard FileManager.default.fileExists(atPath: cacheFile.path) else {
    fail("no usage numbers yet. Open Headroom, which saves them for this command.")
}
#endif

let now = Date()
let report = UsageReport(Engine.savedStates(at: cacheFile)[provider.id] ?? ProviderState(), now: now)
print(arguments.contains("--json") ? report.json() : report.text(name: provider.name, now: now))
#if os(Linux)
await SelfUpdate.checkDaily()
#endif
