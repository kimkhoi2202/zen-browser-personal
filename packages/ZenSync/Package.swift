// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZenSync",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ZenSync", targets: ["ZenSync"]),
    ],
    targets: [
        .target(name: "ZenSync"),
        .testTarget(name: "ZenSyncTests", dependencies: ["ZenSync"]),
    ]
)
