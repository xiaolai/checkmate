// swift-tools-version: 6.0
import PackageDescription
import Foundation
let releaseSettings = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Version.env"), encoding: .utf8)
let minimumMacOS = releaseSettings.split(separator: "\n").first { $0.hasPrefix("CHECKMATE_MINIMUM_MACOS=") }!.split(separator: "=", maxSplits: 1)[1]
let package = Package(
    name: "Checkmate",
    // The String Catalog's source language; the app ships English only for now (CheckmateAssets holds the catalog).
    defaultLocalization: "en",
    platforms: [.macOS(String(minimumMacOS)), .iOS("17.0")],
    products: [.library(name: "CheckmateDomain", targets: ["CheckmateDomain"]), .library(name: "CheckmateContent", targets: ["CheckmateContent"]), .library(name: "CheckmateRules", targets: ["CheckmateRules"]), .library(name: "CheckmateApplication", targets: ["CheckmateApplication"]), .executable(name: "CheckmateMCP", targets: ["CheckmateMCP"]), .executable(name: "CheckmateNative", targets: ["CheckmateNative"]), .executable(name: "CheckmateAcceptance", targets: ["CheckmateAcceptance"])],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1")],
    targets: [
        .target(name: "CheckmateMCPKit", dependencies: ["CheckmateCore", .product(name: "MCP", package: "swift-sdk")]),
        .executableTarget(name: "CheckmateMCP", dependencies: ["CheckmateMCPKit"]),
        .testTarget(name: "CheckmateMCPTests", dependencies: ["CheckmateMCPKit"]),
        .target(name: "CheckmateAssets", dependencies: [], path: "Sources/CheckmateCore", exclude: ["Resources"], resources: [.copy("BundleResources"), .process("Localizable.xcstrings")]),
        .target(name: "CheckmateDomain", dependencies: ["CheckmateAssets"]),
        .target(name: "CheckmateSupport", dependencies: ["CheckmateDomain", "CheckmateAssets"]),
        .target(name: "CheckmateRules", dependencies: ["CheckmateDomain", "CheckmateAssets", "CheckmateSupport"]),
        .target(name: "CheckmateEngine", dependencies: ["CheckmateDomain", "CheckmateRules", "CheckmateSupport", "CheckmateAssets"]),
        .target(name: "CheckmateContent", dependencies: ["CheckmateDomain", "CheckmateSupport", "CheckmateAssets"]),
        .target(name: "CheckmateApplication", dependencies: ["CheckmateDomain", "CheckmateRules", "CheckmateContent", "CheckmateSupport", "CheckmateAssets"]),
        .target(name: "CheckmateMacPlatform", dependencies: ["CheckmateDomain", "CheckmateRules", "CheckmateEngine", "CheckmateContent", "CheckmateApplication", "CheckmateSupport", "CheckmateAssets"]),
        .target(name: "CheckmateCore", dependencies: ["CheckmateDomain", "CheckmateRules", "CheckmateEngine", "CheckmateContent", "CheckmateApplication", "CheckmateMacPlatform", "CheckmateSupport", "CheckmateAssets"], path: "Sources/CheckmateComposition"),
        .executableTarget(name: "CheckmateNative", dependencies: ["CheckmateCore"]),
        .executableTarget(name: "CheckmateAcceptance", dependencies: ["CheckmateCore"], path: "Tools/Acceptance"),
        // Mini-game calibration (WI-016): plays Domain's search and reference players only, on the test host.
        .executableTarget(name: "CheckmateMiniGameCalibration", dependencies: ["CheckmateDomain"], path: "Tools/MiniGameCalibration"),
        // Standard-rule calibration (WI-020): plays the opponent levels with the bundled Stockfish, on the test host.
        .executableTarget(name: "CheckmatePositionGameCalibration", dependencies: ["CheckmateDomain", "CheckmateRules", "CheckmateEngine", "CheckmateApplication"], path: "Tools/PositionGameCalibration"),
        .testTarget(name: "CheckmateCoreTests", dependencies: ["CheckmateTestSupport", "CheckmateCore", "CheckmateDomain", "CheckmateSupport", "CheckmateRules", "CheckmateEngine", "CheckmateContent", "CheckmateApplication", "CheckmateMacPlatform"]),
        .testTarget(name: "CheckmateNativeTests", dependencies: ["CheckmateTestSupport", "CheckmateCore", "CheckmateNative", "CheckmateDomain", "CheckmateSupport", "CheckmateRules", "CheckmateEngine", "CheckmateContent", "CheckmateApplication", "CheckmateMacPlatform"]),
        .target(name: "CheckmateTestSupport", dependencies: ["CheckmateDomain", "CheckmateRules", "CheckmateEngine", "CheckmateSupport", "CheckmateContent"], path: "Tests/CheckmateTestSupport"),
        .testTarget(name: "CheckmateDomainTests", dependencies: ["CheckmateDomain"])
    ],
    swiftLanguageModes: [.v5]
)
// A warning in this project's Swift is a compile error. It fails the compile itself, so no cached build can hide it,
// and no build log has to be read for it to be seen.
for target in package.targets { target.swiftSettings = (target.swiftSettings ?? []) + [.unsafeFlags(["-warnings-as-errors"])] }
