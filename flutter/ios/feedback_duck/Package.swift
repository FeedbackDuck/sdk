// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "feedback_duck",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "feedback-duck",
            targets: ["feedback_duck"]
        )
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "feedback_duck",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ],
            resources: [
                .process("Vendor/Resources")
            ]
        )
    ]
)
