// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Gtree",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Gtree", targets: ["Gtree"]),
        .library(name: "GtreeCore", targets: ["GtreeCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.19.0")
    ],
    targets: [
        .target(name: "GtreeCore"),
        .executableTarget(name: "Gtree", dependencies: ["GtreeCore", .product(name: "SwiftTerm", package: "SwiftTerm")], path: "Sources/GtreeApp",
            resources: [.copy("Markdown/Renderer")]),
        .testTarget(name: "GtreeCoreTests", dependencies: ["GtreeCore"]),
        .testTarget(name: "GtreeAppTests", dependencies: ["Gtree", .product(name: "SwiftTerm", package: "SwiftTerm")])
    ],
    swiftLanguageModes: [.v6]
)
