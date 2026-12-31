// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clipin",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        // 纯 Foundation 逻辑层：设置、快捷键模型等，可独立单测。
        .target(
            name: "ClipinCore",
            path: "Sources/ClipinCore"
        ),
        // AppKit 菜单栏应用本体。
        .executableTarget(
            name: "Clipin",
            dependencies: ["ClipinCore"],
            path: "Sources/Clipin"
        ),
        .testTarget(
            name: "ClipinCoreTests",
            dependencies: ["ClipinCore"],
            path: "Tests/ClipinCoreTests"
        ),
    ]
)
