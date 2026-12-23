// swift-tools-version: 6.2
// Modified from swift-compositions/swift-testing-performance 0.3.1
// (1a1967f7acfcb081e57122db463817c142cc7186).
// MemoryAllocation is a local clean-room target because the upstream
// repository was removed.
// Tests and DocC from the upstream package are omitted.

import PackageDescription

let package = Package(
    name: "swift-testing-performance",
    platforms: [
        .macOS(.v26),
        .iOS(.v26),
        .tvOS(.v26),
        .watchOS(.v26),
        .visionOS(.v26),
    ],
    products: [
        .library(
            name: "MemoryAllocation",
            targets: ["MemoryAllocation"]
        ),
        .library(
            name: "TestingPerformance",
            targets: ["TestingPerformance"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-numerics", from: "1.1.1")
    ],
    targets: [
        .target(
            name: "MemoryAllocation"
        ),
        .target(
            name: "TestingPerformance",
            dependencies: [
                .product(name: "Numerics", package: "swift-numerics"),
                "MemoryAllocation"
            ]
        )
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin].contains(target.type) {
    let existing = target.swiftSettings ?? []
    target.swiftSettings = existing + [
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility")
    ]
}
