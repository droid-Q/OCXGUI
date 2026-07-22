// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OCXGUI",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "OCXGUI", targets: ["OCXGUI"])
    ],
    targets: [
        .executableTarget(name: "OCXGUI"),
        .testTarget(name: "OCXGUITests", dependencies: ["OCXGUI"])
    ]
)
