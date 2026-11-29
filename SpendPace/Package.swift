// swift-tools-version:5.9
// Lets the budget maths in Core/ be unit-tested with `swift test` (on a Mac or
// Linux, no Xcode needed). The app itself is built from project.yml.
import PackageDescription

let package = Package(
    name: "SpendCore",
    targets: [
        .target(name: "SpendCore", path: "Core"),
        .testTarget(name: "SpendCoreTests", dependencies: ["SpendCore"], path: "Tests/SpendCoreTests"),
    ]
)
