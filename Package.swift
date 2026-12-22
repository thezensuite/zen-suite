// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ZenSuite",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ZenSuiteModule", targets: ["ZenSuiteModule"])],
    dependencies: [
        .package(url: "https://github.com/thezensuite/zen-kit.git", revision: "1666a1c50b35fabacd91a7dcedcf944971f43e83"),
    ],
    targets: [
        .target(name: "ZenSuiteModule", dependencies: [
            .product(name: "ZenModule", package: "zen-kit"),
            .product(name: "ZenUI", package: "zen-kit"),
            .product(name: "ZenCompatibility", package: "zen-kit"),
            .product(name: "ZenSystem", package: "zen-kit")
        ], path: "Sources", exclude: ["Launcher"]),
        .executableTarget(name: "ZenSuite", dependencies: ["ZenSuiteModule"], path: "Sources/Launcher",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "SettingsTests", dependencies: ["ZenSuiteModule",
            .product(name: "ZenModule", package: "zen-kit"),
            .product(name: "ZenSystem", package: "zen-kit"),
            .product(name: "ZenSnapshots", package: "zen-kit")])
    ]
)
