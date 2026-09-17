// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "JobFit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "JobFitKit", targets: ["JobFitKit"]),
        .executable(name: "JobFitApp", targets: ["JobFitApp"]),
        .executable(name: "jobfit-eval", targets: ["jobfit-eval"]),
    ],
    targets: [
        .target(name: "JobFitKit"),
        // The Mac app's views plus the code it shares with the iPhone app. The app you run is
        // built from JobFit.xcodeproj; this target keeps `swift build` compiling the same files.
        .executableTarget(
            name: "JobFitApp",
            dependencies: ["JobFitKit"],
            path: "Sources",
            exclude: ["JobFitApp/JobFit.entitlements", "JobFitApp/Info.plist"],
            sources: ["JobFitApp", "JobFitShared"]
        ),
        .executableTarget(name: "jobfit-eval", dependencies: ["JobFitKit"]),
        .testTarget(name: "JobFitKitTests", dependencies: ["JobFitKit"]),
    ]
)
