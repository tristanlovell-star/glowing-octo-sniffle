// swift-tools-version:5.9
// Lets the logic that doesn't need an iPhone (the voice gate, conversation grouping, context book,
// day pack layout) be unit-tested with `swift test` on a Mac or Linux, no Xcode needed.
// The apps themselves are built from project.yml.
import PackageDescription

let package = Package(
    name: "Earshot",
    targets: [
        .target(name: "Earshot", path: ".", sources: [
            "Shared/VoiceGate.swift",
            "Shared/CapturedSegment.swift",
            "Shared/Link.swift",
            "Core/Models.swift",
            "Core/Transcript.swift",
            "Core/DayPack.swift",
            "Core/ICS.swift",
            "Core/DemoData.swift",
        ]),
        .testTarget(name: "EarshotTests", dependencies: ["Earshot"], path: "Tests"),
    ]
)
