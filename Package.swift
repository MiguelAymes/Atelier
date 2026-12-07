// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Atelier",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Atelier", targets: ["Atelier"])],
    targets: [
        .target(name: "AtelierCore"),
        .executableTarget(name: "Atelier", dependencies: ["AtelierCore"]),
        .testTarget(name: "AtelierCoreTests", dependencies: ["AtelierCore"]),
        .testTarget(name: "AtelierTests", dependencies: ["Atelier"])
    ]
)
