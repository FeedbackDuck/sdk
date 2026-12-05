// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "FeedbackDuck",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "FeedbackDuck",
            targets: ["FeedbackDuck"]
        )
    ],
    targets: [
        .target(
            name: "FeedbackDuck",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "FeedbackDuckTests",
            dependencies: ["FeedbackDuck"]
        )
    ]
)
