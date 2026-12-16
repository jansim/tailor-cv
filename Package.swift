// swift-tools-version: 6.0
import PackageDescription

// Tailor runs typst and git, which are not bundled: they are found at run time, e.g. where Homebrew
// puts them (`brew install typst git`). See Sources/TailorCore/Tool.swift.
// The app needs macOS; the core library, the command-line tool and the tests also build on Linux.
var products: [Product] = [
    .executable(name: "tailor", targets: ["tailor"]),
    .library(name: "TailorCore", targets: ["TailorCore"]),
]
var targets: [Target] = [
    .target(name: "TailorCore"),
    .executableTarget(name: "tailor", dependencies: ["TailorCore"]),
    .testTarget(name: "TailorCoreTests", dependencies: ["TailorCore"]),
]
#if os(macOS)
products.append(.executable(name: "TailorApp", targets: ["TailorApp"]))
targets.append(.executableTarget(name: "TailorApp", dependencies: ["TailorCore"]))
#endif

let package = Package(
    name: "tailor",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5]
)
