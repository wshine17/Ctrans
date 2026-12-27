// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Ctrans",
    platforms: [.macOS("15.0")],
    products: [.executable(name: "Ctrans", targets: ["Ctrans"])],
    targets: [
        .executableTarget(name: "Ctrans"),
        .testTarget(name: "CtransTests", dependencies: ["Ctrans"])
    ],
    swiftLanguageVersions: [.v5]
)
