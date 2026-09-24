// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "castburn",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "CastBurnEngine"
        ),
        .executableTarget(
            name: "castburn",
            dependencies: ["CastBurnEngine"]
        ),
        .executableTarget(
            name: "castburn-probe",
            dependencies: ["CastBurnEngine"]
        ),
        .executableTarget(
            name: "selftest",
            dependencies: ["CastBurnEngine"]
        ),
    ]
)
