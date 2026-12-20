// swift-tools-version: 6.0
import PackageDescription

// No external dependencies on purpose. Everything here builds from Apple's SDK.
let package = Package(
    name: "MicSwitch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MicSwitch", targets: ["MicSwitch"])
    ],
    targets: [
        // All the logic that can be tested without touching real hardware lives here.
        .target(name: "MicSwitchCore"),
        // The thin app shell: lifecycle, login item, CLI commands.
        .executableTarget(name: "MicSwitch", dependencies: ["MicSwitchCore"]),
        .testTarget(name: "MicSwitchTests", dependencies: ["MicSwitchCore"])
    ],
    swiftLanguageModes: [.v6]
)
