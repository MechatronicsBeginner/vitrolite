// swift-tools-version: 5.9
// The app itself is built from Vitrolite.xcodeproj. This package exists so the
// engine in Vitrolite/Core can be tested with `swift test`, even without a Mac.
import PackageDescription

let package = Package(
    name: "VitroliteCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    targets: [
        .target(name: "VitroliteCore", path: "Vitrolite/Core"),
        .testTarget(name: "VitroliteCoreTests", dependencies: ["VitroliteCore"], path: "Tests/VitroliteCoreTests", exclude: ["Fixtures"]),
    ]
)
