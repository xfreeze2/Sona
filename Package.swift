// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Sona",
    platforms: [.macOS(.v12)],
    products: [.executable(name: "Sona", targets: ["Sona"])],
    targets: [
        .target(name: "SonaCore"),
        .executableTarget(name: "Sona", dependencies: ["SonaCore"]),
        .testTarget(name: "SonaCoreTests", dependencies: ["SonaCore"]),
        .testTarget(name: "SonaTests", dependencies: ["Sona", "SonaCore"])
    ],
    swiftLanguageVersions: [.v5]
)
