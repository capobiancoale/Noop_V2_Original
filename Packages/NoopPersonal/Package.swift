// swift-tools-version:5.9
import PackageDescription

// Pure, Foundation-only: no GRDB and no other NOOP package, so it builds and tests on Linux too.
let package = Package(
    name: "NoopPersonal",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [.library(name: "NoopPersonal", targets: ["NoopPersonal"])],
    targets: [
        .target(name: "NoopPersonal"),
        .testTarget(
            name: "NoopPersonalTests",
            dependencies: ["NoopPersonal"],
            resources: [.copy("Resources")]
        ),
    ]
)
