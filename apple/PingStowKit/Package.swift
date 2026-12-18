// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PingStowKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PingStowKit", targets: ["PingStowKit"])],
    targets: [
        .target(name: "PingStowKit", linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "PingStowKitTests", dependencies: ["PingStowKit"]),
    ]
)
