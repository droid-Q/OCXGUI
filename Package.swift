// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OcxDeck",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "OcxDeck", targets: ["OcxDeck"])
    ],
    targets: [
        .executableTarget(name: "OcxDeck"),
        .testTarget(name: "OcxDeckTests", dependencies: ["OcxDeck"])
    ]
)
