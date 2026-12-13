// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TuneMender",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TuneMenderCore", targets: ["TuneMenderCore"]),
        .executable(name: "tunemender", targets: ["tunemender"]),
        .executable(name: "TuneMenderApp", targets: ["TuneMenderApp"]),
    ],
    targets: [
        // TagLib 2.x from Homebrew: `brew install taglib`.
        .systemLibrary(name: "CTagLibSys", pkgConfig: "taglib", providers: [.brew(["taglib"])]),
        // Thin C++ bridge exposing a C API to Swift.
        .target(name: "TagBridge", dependencies: ["CTagLibSys"]),
        // Acquire and release, for the rings two sound threads share.
        .target(name: "CAtomics"),
        .target(name: "TuneMenderCore", dependencies: ["TagBridge", "CAtomics"]),
        .executableTarget(name: "tunemender", dependencies: ["TuneMenderCore"]),
        // SwiftUI app. Named TuneMenderApp because `tunemender` and `TuneMender` collide on a case-insensitive disk.
        .executableTarget(name: "TuneMenderApp", dependencies: ["TuneMenderCore"]),
        .testTarget(name: "TuneMenderCoreTests", dependencies: ["TuneMenderCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
