// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "JobFit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "JobFitKit", targets: ["JobFitKit"]),
        .executable(name: "jobfit-eval", targets: ["jobfit-eval"]),
    ],
    targets: [
        .target(name: "JobFitKit"),
        .executableTarget(name: "jobfit-eval", dependencies: ["JobFitKit"]),
        .testTarget(name: "JobFitKitTests", dependencies: ["JobFitKit"]),
    ]
)
