// swift-tools-version: 6.0
import PackageDescription

// One product only: the `cowork` executable. The libraries this is built from are
// internal compiler boundaries, deliberately not published — merging two of them
// later must not be an external source-breaking change. See docs/architecture.md.
let package = Package(
    name: "cowork",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "cowork", targets: ["cowork"]),
    ],
    targets: [
        // Routing only. Business logic here would bypass every seam, because this
        // target imports both authority and non-authority modules by construction.
        .executableTarget(name: "cowork"),
    ]
)
