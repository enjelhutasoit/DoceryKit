// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AdoptionProbe",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/enjelhutasoit/DoceryKit.git", exact: "1.0.0")],
    targets: [.executableTarget(name: "AdoptionProbe", dependencies: [
        .product(name: "DoceryKit", package: "DoceryKit")
    ])]
)
