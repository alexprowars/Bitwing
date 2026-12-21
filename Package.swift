// swift-tools-version: 6.2
import PackageDescription

// The optional binary is downloaded and verified by make dmg. Normal development
// builds and tests stay offline and never receive public update prompts.
let distribution = Context.environment["BITWING_DISTRIBUTION"] == "1"
let updateTargets: [Target] = distribution ? [
    .binaryTarget(name: "Sparkle", path: ".build/distribution/Sparkle/Sparkle.xcframework")
] : []

let package = Package(
    name: "Bitwing",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Bitwing", targets: ["Bitwing"])],
    dependencies: [.package(path: "Tools/MediaNameParser")],
    targets: [
        .target(name: "TorrentKit", dependencies: ["MediaNameParser"]),
        .executableTarget(
            name: "Bitwing",
            dependencies: distribution ? ["TorrentKit", "Sparkle"] : ["TorrentKit"],
            swiftSettings: distribution ? [.define("BITWING_UPDATES")] : [],
            linkerSettings: distribution ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])] : []
        ),
        .testTarget(name: "TorrentKitTests", dependencies: ["TorrentKit"]),
        .testTarget(name: "BitwingTests", dependencies: ["Bitwing", "TorrentKit"])
    ] + updateTargets
)
