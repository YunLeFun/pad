// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PadApple",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PadProtocol", targets: ["PadProtocol"]),
        .library(name: "PadHostCore", targets: ["PadHostCore"]),
        .library(name: "PadClientCore", targets: ["PadClientCore"]),
    ],
    targets: [
        .target(
            name: "PadProtocol"
        ),
        .target(name: "PadReminderTransport", dependencies: ["PadProtocol"]),
        .target(name: "PadControlTransport", dependencies: ["PadProtocol"]),
        .target(name: "PadMotionTransport", dependencies: ["PadProtocol"]),
        .target(name: "PadLiveViewTransport", dependencies: ["PadProtocol"]),
        .target(
            name: "PadHostCore",
            dependencies: ["PadProtocol", "PadControlTransport", "PadMotionTransport", "PadLiveViewTransport", "PadReminderTransport"]
        ),
        .target(
            name: "PadClientCore",
            dependencies: ["PadProtocol", "PadControlTransport", "PadMotionTransport", "PadLiveViewTransport", "PadReminderTransport"]
        ),
        .testTarget(
            name: "PadProtocolTests",
            dependencies: ["PadProtocol"]
        ),
        .testTarget(
            name: "PadHostCoreTests",
            dependencies: ["PadProtocol", "PadHostCore", "PadClientCore", "PadControlTransport", "PadMotionTransport", "PadLiveViewTransport", "PadReminderTransport"]
        ),
        .testTarget(
            name: "PadClientCoreTests",
            dependencies: ["PadProtocol", "PadClientCore", "PadControlTransport", "PadLiveViewTransport"]
        ),
    ]
)
