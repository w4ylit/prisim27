// swift-tools-version:5.9
// BitChord's YouTube stream resolver, copied as it stands (GPL-3.0, see LICENSE-BitChord).
// It lives in its own package so its type names do not clash with SwiftyTube inside the app.
// Only the iOS 15 shims and the three helpers the resolver uses are copied with it.
import PackageDescription

let package = Package(
    name: "BitChordStreams",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "StreamResolution", targets: ["StreamResolution"]),
        .library(name: "BitChordCore", targets: ["BitChordCore"]),
        .library(name: "BitChordCompat", targets: ["BitChordCompat"]),
    ],
    targets: [
        .target(name: "BitChordCompat", path: "Sources/BitChordCompat"),
        .target(name: "BitChordCore", dependencies: ["BitChordCompat"], path: "Sources/BitChordCore"),
        .target(
            name: "StreamResolution",
            dependencies: ["BitChordCompat", "BitChordCore"],
            path: "Sources/StreamResolution"
        ),
    ]
)
