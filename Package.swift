// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "headroom",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        // For the iOS app in iOS/, which Xcode builds rather than SwiftPM.
        .library(name: "HeadroomCore", targets: ["HeadroomCore"]),
        .library(name: "HeadroomAccounts", targets: ["HeadroomAccounts"]),
    ],
    targets: [
        // Every platform: the providers' endpoints and responses, and the
        // engine that decides when to fetch and keeps the numbers.
        .target(name: "HeadroomCore"),
        // Mac, Linux, and Windows: the sessions Claude Code, Codex, and
        // Antigravity CLI already have.
        .target(
            name: "HeadroomBorrow",
            dependencies: ["HeadroomCore"],
            linkerSettings: [.linkedLibrary("Advapi32", .when(platforms: [.windows]))]
        ),
        // Mac only: updating the app, and the `headroom` command's link.
        // HeadroomBorrow is for its Subprocess.
        .target(name: "HeadroomMac", dependencies: ["HeadroomCore", "HeadroomBorrow"]),
        // Windows only: updating the app, and the `headroom` command's shims.
        .target(
            name: "HeadroomWin",
            dependencies: ["HeadroomCore", "HeadroomBorrow"],
            linkerSettings: [
                .linkedLibrary("Advapi32", .when(platforms: [.windows])),
                .linkedLibrary("User32", .when(platforms: [.windows])),
            ]
        ),
        // Sessions of our own, signed in from the app, for where there is no
        // CLI to borrow one from (the phone), or on desktop when asked to.
        .target(
            name: "HeadroomAccounts",
            dependencies: ["HeadroomCore"],
            linkerSettings: [
                .linkedLibrary("Bcrypt", .when(platforms: [.windows])),
                .linkedLibrary("Crypt32", .when(platforms: [.windows])),
                .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
            ]
        ),
        // Shared desktop app logic (macOS and Windows): preferences, multi-account
        // merging and directory discovery, and status icon spec.
        .target(name: "HeadroomDesktop", dependencies: ["HeadroomCore", "HeadroomBorrow", "HeadroomAccounts"]),

        // The macOS menu bar app.
        .executableTarget(name: "Headroom", dependencies: ["HeadroomCore", "HeadroomBorrow", "HeadroomMac", "HeadroomAccounts", "HeadroomDesktop"]),
        // The Windows system tray app.
        .executableTarget(
            name: "HeadroomWindows",
            dependencies: ["HeadroomCore", "HeadroomBorrow", "HeadroomWin", "HeadroomAccounts", "HeadroomDesktop"],
            exclude: ["AppIcon.rc"],
            linkerSettings: [
                .linkedLibrary("User32", .when(platforms: [.windows])),
                .linkedLibrary("Gdi32", .when(platforms: [.windows])),
                .linkedLibrary("Shell32", .when(platforms: [.windows])),
                .linkedLibrary("Advapi32", .when(platforms: [.windows])),
                .linkedLibrary("Dwmapi", .when(platforms: [.windows])),
                .linkedLibrary("Ole32", .when(platforms: [.windows])),
            ]
        ),
        // The `headroom` command, inside the app on a Mac and on its own on
        // Linux and Windows. Not "headroom": it would collide with "Headroom"
        // on a case-insensitive disk, both in .build and in the app bundle.
        .executableTarget(
            name: "headroom-cli",
            dependencies: ["HeadroomCore", "HeadroomBorrow"],
            linkerSettings: [
                .linkedLibrary("User32", .when(platforms: [.windows])),
                .linkedLibrary("Shell32", .when(platforms: [.windows])),
            ]
        ),

        .testTarget(name: "HeadroomCoreTests", dependencies: ["HeadroomCore"]),
        .testTarget(name: "HeadroomBorrowTests", dependencies: ["HeadroomCore", "HeadroomBorrow"]),
        .testTarget(name: "HeadroomMacTests", dependencies: ["HeadroomBorrow", "HeadroomMac"]),
        .testTarget(name: "HeadroomWinTests", dependencies: ["HeadroomCore", "HeadroomBorrow", "HeadroomWin"]),
        .testTarget(name: "HeadroomAccountsTests", dependencies: ["HeadroomCore", "HeadroomAccounts"]),
        .testTarget(name: "HeadroomDesktopTests", dependencies: ["HeadroomCore", "HeadroomBorrow", "HeadroomAccounts", "HeadroomDesktop"]),
    ]
)

#if os(Linux)
// Only the command, which borrows the CLIs' sessions: the rest needs AppKit,
// or Apple's frameworks for logins of our own.
let linux: Set = ["HeadroomCore", "HeadroomBorrow", "headroom-cli", "HeadroomCoreTests", "HeadroomBorrowTests"]
package.targets.removeAll { !linux.contains($0.name) }
package.products.removeAll { !linux.contains($0.name) }
#elseif os(Windows)
let windows: Set = [
    "HeadroomCore", "HeadroomBorrow", "HeadroomWin", "HeadroomAccounts", "HeadroomDesktop",
    "HeadroomWindows", "headroom-cli",
    "HeadroomCoreTests", "HeadroomBorrowTests", "HeadroomWinTests", "HeadroomAccountsTests", "HeadroomDesktopTests",
]
package.targets.removeAll { !windows.contains($0.name) }
package.products.removeAll { !windows.contains($0.name) }
package.targets.first { $0.name == "headroom-cli" }?.dependencies.append("HeadroomWin")
#else
// On a Mac the command also updates the app. Drop Windows-only targets.
let windowsOnly: Set = ["HeadroomWin", "HeadroomWindows", "HeadroomWinTests"]
package.targets.removeAll { windowsOnly.contains($0.name) }
package.targets.first { $0.name == "headroom-cli" }?.dependencies.append("HeadroomMac")
#endif
