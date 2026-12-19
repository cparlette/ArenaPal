// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ArenaPal",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ArenaPalCore",
            targets: ["ArenaPalCore"]
        ),
        .executable(
            name: "ArenaPal",
            targets: ["ArenaPal"]
        )
    ],
    targets: [
        .target(
            name: "ArenaPalCore",
            path: "Sources/ArenaPalCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "ArenaPal",
            dependencies: ["ArenaPalCore"],
            path: "Sources/ArenaPal",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "ArenaPalCoreTests",
            dependencies: ["ArenaPalCore"],
            path: "Tests/ArenaPalCoreTests"
        )
    ]
)
