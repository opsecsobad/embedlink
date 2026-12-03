// swift-tools-version:6.0
// EmbedLinkCore: platform-independent heart of the EmbedLink iPhone app.
// JSON Lines framing, PROTOCOL.md message models, the request/reply link client,
// Flipper .ir/.sub/.nfc parsers, file store, WiGLE CSV, finder/wardrive/visualizer
// logic, the MockPeripheral device simulator and the observable AppModel.
// Builds and tests on Linux (no Apple frameworks), so the core is verified without a Mac.
import PackageDescription

let package = Package(
    name: "EmbedLinkCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EmbedLinkCore", targets: ["EmbedLinkCore"]),
    ],
    targets: [
        .target(name: "EmbedLinkCore"),
        .testTarget(name: "EmbedLinkCoreTests", dependencies: ["EmbedLinkCore"]),
    ],
    swiftLanguageModes: [.v6]
)
