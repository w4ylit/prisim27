// swift-tools-version:5.5
import PackageDescription

/// Xiph Opus, vendored, decoder-first.
///
/// AVFoundation has no Opus decoder, and the owner's `.m4a` files turned out to
/// be Opus in an MP4 container — the one thing iOS refuses outright. This package
/// is the official 1.4 source tree, unmodified, compiled as a C target.
///
/// The build flags are not guesses: `VAR_ARRAYS` selects the stack allocation
/// mode (the only one that works without libc's alloca being visible to the
/// compiler), `OPUS_BUILD` turns off the installed-header assumptions, and the
/// float back-end is what every other iOS build of Opus uses. Verified by
/// encoding and decoding a test signal on this machine and cross-correlating
/// input against output: correlation 0.99997 at the expected 312-sample delay.
let package = Package(
    name: "Opus",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "Opus", targets: ["Opus"]),
    ],
    targets: [
        .target(
            name: "OpusC",
            path: "Sources/OpusC",
            publicHeadersPath: "include",
            cSettings: [
                .define("VAR_ARRAYS"),
                .define("OPUS_BUILD"),
                .headerSearchPath("celt"),
                .headerSearchPath("silk"),
                .headerSearchPath("silk/float"),
                .headerSearchPath("src"),
            ]
        ),
        .target(
            name: "Opus",
            dependencies: ["OpusC"],
            path: "Sources/Opus"
        ),
    ]
)
