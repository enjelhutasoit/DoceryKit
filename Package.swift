// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DoceryKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DoceryKit", targets: ["DoceryKit"]),
        .library(name: "DoceryUI", targets: ["DoceryUI"])
    ],
    targets: [
        .target(name: "DoceryKit"),
        .target(name: "DoceryUI", dependencies: ["DoceryKit"]),
        .testTarget(name: "DoceryKitTests", dependencies: ["DoceryKit"])
    ],
    swiftLanguageModes: [.v6]
)
