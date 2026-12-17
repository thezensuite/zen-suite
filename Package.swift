// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ZenSuite",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ZenSuiteModule", targets: ["ZenSuiteModule"])],
    dependencies: [
        .package(url: "https://github.com/thezensuite/zen-kit.git", revision: "ecd4b0d5fe8db76eda55b4eb88c61ca8e301ee9b"),
        .package(url: "https://github.com/thezensuite/alt-tab-zen.git", revision: "9ecab47992a750da97ab78aad7a7acd95b06619d"),
        .package(url: "https://github.com/thezensuite/bar-zen.git", revision: "e282b9c4d94de3fc66f283c6c047c8d8454f9d7f"),
        .package(url: "https://github.com/thezensuite/cmd-v-zen.git", revision: "e96bbfe115e5df2c890ed8d07e9d7d515886185a")
    ],
    targets: [
        .target(name: "ZenSuiteModule", dependencies: [
            .product(name: "AltTabModule", package: "alt-tab-zen"),
            .product(name: "BarModule", package: "bar-zen"),
            .product(name: "ClipboardModule", package: "cmd-v-zen"),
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
