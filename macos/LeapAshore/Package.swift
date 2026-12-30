// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LeapAshore",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "LeapAshoreDesktop"),
        .testTarget(name: "DesktopTests", dependencies: ["LeapAshoreDesktop"]),
    ]
)
