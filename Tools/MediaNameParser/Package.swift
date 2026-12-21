// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MediaNameParser",
    products: [
        .library(name: "MediaNameParser", targets: ["MediaNameParser"]),
        .executable(name: "parse-media", targets: ["ParseMedia"])
    ],
    targets: [
        .target(name: "MediaNameParser"),
        .executableTarget(name: "ParseMedia", dependencies: ["MediaNameParser"]),
        .testTarget(name: "MediaNameParserTests", dependencies: ["MediaNameParser"])
    ]
)
