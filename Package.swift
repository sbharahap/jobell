// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Jobell",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "JobellKit", targets: ["JobellKit"]),
        .executable(name: "JobellApp", targets: ["JobellApp"]),
        .executable(name: "jobell-eval", targets: ["jobell-eval"]),
    ],
    targets: [
        .target(name: "JobellKit"),
        // The Mac app's views plus the code it shares with the iPhone app. The app you run is
        // built from Jobell.xcodeproj; this target keeps `swift build` compiling the same files.
        .executableTarget(
            name: "JobellApp",
            dependencies: ["JobellKit"],
            path: "Sources",
            exclude: ["JobellApp/Jobell.entitlements", "JobellApp/Info.plist"],
            sources: ["JobellApp", "JobellShared"]
        ),
        .executableTarget(name: "jobell-eval", dependencies: ["JobellKit"]),
        .testTarget(name: "JobellKitTests", dependencies: ["JobellKit"]),
    ]
)
