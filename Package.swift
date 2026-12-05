// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NotesCal",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(
            name: "NotesCal",
            path: "Sources/NotesCal"
        ),
        // Unit tests for the pure timeline logic; run in CI (.github/workflows/swift.yml).
        .testTarget(
            name: "NotesCalTests",
            dependencies: ["NotesCal"],
            path: "Tests/NotesCalTests"
        ),
    ]
)
