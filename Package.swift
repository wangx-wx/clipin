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
        // AppKit 界面与应用核心模块：供可执行入口与 UI 自动化测试共同导入。
        .target(
            name: "ClipinApp",
            dependencies: ["ClipinCore"],
            path: "Sources/Clipin"
        ),
        // AppKit 菜单栏应用可执行入口。
        .executableTarget(
            name: "Clipin",
            dependencies: ["ClipinApp"],
            path: "Sources/ClipinMain"
        ),
        .testTarget(
            name: "ClipinCoreTests",
            dependencies: ["ClipinCore"],
            path: "Tests/ClipinCoreTests"
        ),
        .testTarget(
            name: "ClipinUITests",
            dependencies: ["ClipinApp", "ClipinCore"],
            path: "Tests/ClipinUITests"
        ),
    ]
)
