// swift-tools-version: 6.0
import Foundation
import PackageDescription

let waddlyPath = ProcessInfo.processInfo.environment["WADDLY_PACKAGE_PATH"] ?? "../.."

let package = Package(
    name: "WaddlyBench",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "Waddly", path: waddlyPath)
    ],
    targets: [
        .executableTarget(
            name: "waddly-bench",
            dependencies: [
                .product(name: "WaddlyCore", package: "Waddly")
            ],
            path: "Sources/WaddlyBench"
        )
    ]
)
