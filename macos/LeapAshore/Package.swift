// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LeapAshore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MiniSkydiveKit", path: "SkydiveRuntime/.build/MiniSkydiveKit",
                sources: ["MiniSkydiveTypes.swift", "QuartzActionExecutor.swift"]),
        .executableTarget(name: "LeapAshoreDesktop", dependencies: ["MiniSkydiveKit"]),
        .testTarget(name: "DesktopTests", dependencies: ["LeapAshoreDesktop"]),
    ]
)
