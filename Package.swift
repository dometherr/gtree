// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Gtree",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Gtree", targets: ["Gtree"]),
        .library(name: "GtreeCore", targets: ["GtreeCore"])
    ],
    targets: [
        .target(name: "GtreeCore"),
        .executableTarget(name: "Gtree", dependencies: ["GtreeCore"], path: "Sources/GtreeApp",
            resources: [.copy("Markdown/Renderer")]),
        .testTarget(name: "GtreeCoreTests", dependencies: ["GtreeCore"])
    ],
    swiftLanguageModes: [.v6]
)
