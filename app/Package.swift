// swift-tools-version:5.9
import PackageDescription

let regex: [SwiftSetting] = [.enableUpcomingFeature("BareSlashRegexLiterals")]

// The core is shared by the Mac app, the iPhone app (project.yml) and the command line tool.
let package = Package(
    name: "Trippy",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "TripwireCore", targets: ["TripwireCore"])],
    targets: [
        .target(name: "TripwireCore", swiftSettings: regex),
        .target(name: "TripwireStore", dependencies: ["TripwireCore"], swiftSettings: regex),
        .executableTarget(name: "TripwireMac", dependencies: ["TripwireCore", "TripwireStore"]),
        .executableTarget(name: "tripwire-cli", dependencies: ["TripwireCore"], path: "Sources/tripwire"),
        .testTarget(name: "TripwireCoreTests", dependencies: ["TripwireCore", "TripwireStore"]),
    ]
)
