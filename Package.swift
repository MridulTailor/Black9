// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Black9",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Black9", targets: ["Black9"])
    ],
    targets: [
        .executableTarget(
            name: "Black9",
            path: "Sources/Black9"
        )
    ]
)
