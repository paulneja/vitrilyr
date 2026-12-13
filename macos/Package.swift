// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Vitrilyr",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Vitrilyr", targets: ["Vitrilyr"]),
    ],
    targets: [
        .target(name: "VitrilyrCore"),
        .executableTarget(
            name: "Vitrilyr",
            dependencies: ["VitrilyrCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("IOKit"),
            ]
        ),
        .testTarget(name: "VitrilyrCoreTests", dependencies: ["VitrilyrCore"]),
    ]
)
