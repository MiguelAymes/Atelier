// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Atelier",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Atelier", targets: ["Atelier"])],
    targets: [
        .target(name: "AtelierCore"),
        .executableTarget(name: "Atelier", dependencies: ["AtelierCore"]),
        .testTarget(name: "AtelierCoreTests", dependencies: ["AtelierCore"])
    ]
)
