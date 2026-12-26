// swift-tools-version: 6.2
import PackageDescription

// scripts/build-appstore.sh sets AFM_APP_STORE to build the App Store edition. See Sources/AFMKit/Edition.swift.
let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)] + (Context.environment["AFM_APP_STORE"] == "1" ? [.define("APP_STORE")] : [])

let package = Package(
    name: "afm-studio",
    // AFM Studio requires macOS 27.1. The macOS 27.0 SDK only accepts deployment targets up to 27.0.x,
    // so raise this to 27.1, along with LSMinimumSystemVersion in scripts/build-app.sh, once the 27.1 SDK is out.
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "afm", targets: ["afm"]),
        .executable(name: "AFMStudio", targets: ["AFMStudio"]),
        .library(name: "AFMKit", targets: ["AFMKit"]),
    ],
    targets: [
        .target(name: "AFMKit", swiftSettings: v5),
        .target(name: "AFMServer", dependencies: ["AFMKit"], swiftSettings: v5),
        .executableTarget(name: "afm", dependencies: ["AFMKit", "AFMServer"], swiftSettings: v5),
        .executableTarget(name: "AFMStudio", dependencies: ["AFMKit", "AFMServer"], swiftSettings: v5),
        .executableTarget(name: "afm-selftest", dependencies: ["AFMKit", "AFMServer"], path: "Tests/SelfTest", swiftSettings: v5),
    ]
)
