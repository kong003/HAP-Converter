// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HAPConverter",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HAPConverterCore"),
        .executableTarget(name: "HAPConverter", dependencies: ["HAPConverterCore"]),
        .testTarget(name: "HAPConverterCoreTests", dependencies: ["HAPConverterCore"]),
    ],
    swiftLanguageModes: [.v5]
)
