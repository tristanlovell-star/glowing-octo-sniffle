// swift-tools-version:5.9
// Lets the chart parser, pitch detector and scoring in Core/ be unit-tested
// with `swift test` (on a Mac or Linux, no Xcode needed). The apps themselves
// are built from project.yml.
import PackageDescription

let package = Package(
    name: "PitchCore",
    targets: [
        .target(name: "PitchCore", path: "Core"),
        .testTarget(name: "PitchCoreTests", dependencies: ["PitchCore"], path: "Tests/PitchCoreTests"),
    ]
)
