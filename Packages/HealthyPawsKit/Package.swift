// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HealthyPawsKit",
    platforms: [.macOS(.v14)],
    products: [
        // GPL-2.0-or-later (see LICENSING.md): what the Scanner and the Updater share with the rest. It depends on
        // nothing else here, so no GPL-3.0 code can reach them through it.
        .library(name: "PawsWire", targets: ["PawsWire"]),
        // How PuggleSoft's apps ask each other things. GuardDog, PMail and TidyPaws keep a copy of its one file.
        .library(name: "PuggleLink", targets: ["PuggleLink"]),
        // What HealthyPaws' app, Helper and rule engine share.
        .library(name: "HealthyPawsKit", targets: ["HealthyPawsKit"]),
        // Keeping the app up to date: shared by the app, the Helper and the update installer service.
        .library(name: "PuggleUpdate", targets: ["PuggleUpdate"]),
    ],
    targets: [
        .target(name: "PawsWire", linkerSettings: [.linkedLibrary("z")]),
        .target(name: "HealthyPawsKit", dependencies: ["PawsWire", "PuggleLink", "PuggleUpdate"]),
        .target(name: "PuggleLink"),
        .target(name: "PuggleUpdate"),
        .testTarget(name: "HealthyPawsKitTests", dependencies: ["HealthyPawsKit", "PawsWire", "PuggleLink"]),
        .testTarget(name: "PuggleUpdateTests", dependencies: ["PuggleUpdate"]),
    ]
)
