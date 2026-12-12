// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "CheckmatePhone",
    platforms: [.iOS("17.0"), .macOS("14.0")],
    products: [.executable(name: "CheckmatePhone", targets: ["CheckmatePhone"])],
    dependencies: [.package(name: "Checkmate", path: "../..")],
    targets: [
        .target(
            name: "CheckmatePhoneEngine",
            path: "Sources/CheckmatePhoneEngine",
            linkerSettings: [.unsafeFlags(["-L", "../../build/phone-stockfish/lib", "-lphone_stockfish", "-lc++"])]
        ),
        .target(
            name: "CheckmatePhoneBoard",
            dependencies: [
                .product(name: "CheckmateApplication", package: "Checkmate"),
                .product(name: "CheckmateContent", package: "Checkmate"),
            ],
            path: "Sources/CheckmatePhoneBoard"
        ),
        .executableTarget(
            name: "CheckmatePhone",
            dependencies: ["CheckmatePhoneBoard", "CheckmatePhoneEngine"],
            path: "Sources/CheckmatePhone"
        ),
        .testTarget(
            name: "CheckmatePhoneTests",
            dependencies: [
                "CheckmatePhoneBoard",
                "CheckmatePhoneEngine",
                .product(name: "CheckmateApplication", package: "Checkmate"),
                .product(name: "CheckmateContent", package: "Checkmate"),
                .product(name: "CheckmateDomain", package: "Checkmate"),
                .product(name: "CheckmateRules", package: "Checkmate"),
            ],
            path: "Tests/CheckmatePhoneTests"
        ),
    ]
)
for target in package.targets { target.swiftSettings = (target.swiftSettings ?? []) + [.unsafeFlags(["-warnings-as-errors"])] }
