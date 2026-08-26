// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MediaPicker",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        // The only product consumers see: `.package(url: ..., from: "1.0.0")` + `import MediaPicker`.
        .library(name: "MediaPicker", targets: ["MediaPicker"])
    ],
    targets: [
        .target(
            name: "MediaPicker",
            path: "Sources/MediaPicker"
            // No `resources:` entry: this target has none — no asset catalogs, storyboards,
            // xibs, or localization tables. Every icon it uses (e.g. "photo.on.rectangle.angled")
            // is a system SF Symbol. If that ever changes, add `resources: [.process("Resources")]`
            // here and read them via `Bundle.module` from within the target's own source files —
            // that accessor only exists once a target declares at least one resource.
        ),
        .testTarget(
            name: "MediaPickerTests",
            dependencies: ["MediaPicker"],
            path: "Tests/MediaPickerTests"
        )
    ]
)
