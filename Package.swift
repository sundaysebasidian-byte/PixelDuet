// swift-tools-version: 5.9
import Foundation
import PackageDescription

let localUpdates = ProcessInfo.processInfo.environment["PIXEL_LOCAL_UPDATES"] == "1"
let signedUpdates = localUpdates || ProcessInfo.processInfo.environment["PIXEL_SIGNED_UPDATES"] == "1"
let updateDefines: [SwiftSetting] = !signedUpdates ? [] :
    localUpdates ? [.define("PIXEL_SIGNED_UPDATES"), .define("PIXEL_LOCAL_UPDATE_CHANNEL")] : [.define("PIXEL_SIGNED_UPDATES")]
let sparkle: [Package.Dependency] = signedUpdates ? [
    .package(url: "https://github.com/sparkle-project/Sparkle", revision: "ab7d71291238df6e0492143b120c9b696a35f603")
] : []

let package = Package(
    name: "PixelDuet",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PixelDuet", targets: ["PixelDuet"])],
    dependencies: sparkle,
    targets: [
        .executableTarget(name: "PixelDuet",
                          dependencies: signedUpdates ? [.product(name: "Sparkle", package: "Sparkle")] : [],
                          swiftSettings: updateDefines,
                          linkerSettings: signedUpdates ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])] : []),
        .testTarget(name: "PetsRuntimeTests", dependencies: ["PixelDuet"]),
        .testTarget(name: "PetsTelemetryTests", dependencies: ["PixelDuet"])
    ]
)
