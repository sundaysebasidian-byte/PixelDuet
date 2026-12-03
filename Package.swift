// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PixelDuet",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PixelDuet", targets: ["PixelDuet"])],
    targets: [
        .executableTarget(name: "PixelDuet"),
        .testTarget(name: "PetsRuntimeTests", dependencies: ["PixelDuet"]),
        .testTarget(name: "PetsTelemetryTests", dependencies: ["PixelDuet"])
    ]
)
