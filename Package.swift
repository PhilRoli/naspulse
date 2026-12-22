// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NASPulse",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/PhilRoli/menubar-kit", from: "1.4.0")],
    targets: [
        .executableTarget(
            name: "NASPulse",
            dependencies: [.product(name: "MenuBarKit", package: "menubar-kit")],
            path: "Sources/NASPulse"
        ),
        .testTarget(
            name: "NASPulseTests",
            dependencies: ["NASPulse", .product(name: "MenuBarKit", package: "menubar-kit")],
            path: "Tests/NASPulseTests"
        )
    ]
)
