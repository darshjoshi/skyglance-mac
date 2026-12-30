// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "SkyGlance",
    // macOS 26 is the oldest version the redesign supports: one look to build and
    // test, with the system materials and Control Center controls everywhere. It
    // is also the last macOS for Intel Macs, so the universal build still matters.
    platforms: [.macOS(.v26)],
    products: [
        // Libraries, so the Xcode project (project.yml) can link the same code the
        // tests here exercise. The app, its widget and its controls are built by
        // Xcode, because app extensions need bundles and entitlements SwiftPM
        // cannot produce.
        .library(name: "OverheadKit", targets: ["OverheadKit"]),
        .library(name: "PointCloud", targets: ["PointCloud"]),
    ],
    targets: [
        // Shared logic. The widget and the dome view will both depend on this.
        .target(name: "OverheadKit"),
        // Shapes for the point cloud, as plain arrays of positions. No AppKit and
        // no Metal, so every shape can be checked by a test.
        .target(name: "PointCloud"),
        .executableTarget(name: "SkyGlance", dependencies: ["OverheadKit", "PointCloud"]),
        .executableTarget(name: "skyprobe", dependencies: ["OverheadKit"]),
        // SkyGlance is here so the alert-routing decision can be tested. It is an
        // executable target, which SwiftPM has allowed test targets to import
        // since Swift 5.5 because @main is on a type rather than a top-level
        // main.swift. Only `internal` and `public` symbols are reachable, so the
        // private machinery in SkyModel still is not — but the routing rules,
        // the popup anchor maths and the presence checks are, and those are the
        // parts where a silent mistake costs someone their alerts.
        .testTarget(name: "OverheadKitTests", dependencies: ["OverheadKit", "SkyGlance", "PointCloud"]),
        .testTarget(name: "PointCloudTests", dependencies: ["PointCloud"]),
    ],
    // Tools version 6.2 is needed to name macOS 26 above. It would also switch
    // every target to the Swift 6 language mode, which is a migration of its own.
    swiftLanguageModes: [.v5]
)
