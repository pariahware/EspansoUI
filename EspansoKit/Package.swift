// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EspansoKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "EspansoKit", targets: ["EspansoKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.2.0"),
    ],
    targets: [
        .target(name: "EspansoKit", dependencies: ["Yams"]),
        .testTarget(name: "EspansoKitTests", dependencies: ["EspansoKit"]),
        // The app's LibraryModel (symlinked from ../EspansoUI) compiled on its own so its
        // autosave, undo and conflict handling can be unit tested. The app target compiles
        // the same file directly; this target is not linked into the app.
        .target(
            name: "EspansoAppModel",
            dependencies: ["EspansoKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "EspansoAppModelTests",
            dependencies: ["EspansoAppModel", "EspansoKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
