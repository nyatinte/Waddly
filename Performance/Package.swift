// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WaddlyPerformance",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(name: "Waddly", path: ".."),
        .package(name: "swift-testing-performance", path: "Vendor/swift-testing-performance")
    ],
    targets: [
        .testTarget(
            name: "WaddlyMemoryTests",
            dependencies: [
                .product(name: "WaddlyCore", package: "Waddly"),
                .product(name: "TestingPerformance", package: "swift-testing-performance"),
                .product(name: "MemoryAllocation", package: "swift-testing-performance")
            ]
        )
    ]
)
