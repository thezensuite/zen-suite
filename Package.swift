// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ZenSuite",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ZenSuiteModule", targets: ["ZenSuiteModule"])],
    dependencies: [
        .package(url: "https://github.com/thezensuite/zen-kit.git", revision: "ecd4b0d5fe8db76eda55b4eb88c61ca8e301ee9b"),
    ],
    targets: [
        .target(name: "ZenSuiteModule", dependencies: [
            .product(name: "ZenModule", package: "zen-kit"),
            .product(name: "ZenUI", package: "zen-kit"),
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
