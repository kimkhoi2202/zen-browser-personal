// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZenDesign",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "ZenDesign", targets: ["ZenDesign"]),
    ],
    targets: [
        .target(name: "ZenDesign"),
    ]
)
