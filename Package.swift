// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "ProximityLock",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "ProximityLock", targets: ["ProximityLock"])
    ],
    targets: [
        .executableTarget(
            name: "ProximityLock",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "ProximityLockTests",
            dependencies: ["ProximityLock"]
        )
    ]
)
