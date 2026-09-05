// swift-tools-version: 6.2
import PackageDescription

/// The package is filled one feature at a time. The single target here exists so
/// there is something for Xcode to open and for the first red test to import; it
/// is replaced, not extended, when the first feature lands.
let package = Package(
    name: "cowork",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Cowork"),
        .testTarget(name: "CoworkTests", dependencies: ["Cowork"]),
    ],
)
