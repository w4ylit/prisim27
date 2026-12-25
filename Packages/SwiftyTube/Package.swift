// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SwiftyTube",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "SwiftyTube", type: .static, targets: ["SwiftyTube"])
    ],
    dependencies: [
        .package(path: "../SwiftyJS")
    ],
    targets: [
        .target(
            name: "SwiftyTube",
            dependencies: [.product(name: "SwiftyJS", package: "SwiftyJS")],
            path: "SwiftyTube",
            resources: [.copy("Resources/po_token.html")]
        ),
        .testTarget(name: "SwiftyTubeTests", dependencies: ["SwiftyTube"])
    ]
)
