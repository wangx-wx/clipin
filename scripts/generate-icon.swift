#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

/// 生成 Clipin App Icon（A-3 极简画框）全套 macOS iconset 并打包为 Assets/AppIcon.icns。
/// 使用方式：swift scripts/generate-icon.swift

func drawAppIcon(pixelSize: Int, scaleFactor: Int) -> NSBitmapImageRep {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let cg = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(pixelSize) / 120.0
    // 转为左上原点坐标系，与 SVG viewBox="0 0 120 120" 一致
    cg.translateBy(x: 0, y: CGFloat(pixelSize))
    cg.scaleBy(x: scale, y: -scale)

    // 1. macOS Squircle 风格圆角底（6,6,108,108 rx=25）+ 白到极浅蓝灰线性渐变
    let bgRect = CGRect(x: 6, y: 6, width: 108, height: 108)
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 25, cornerHeight: 25, transform: nil)
    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()
    let bgColors = [
        CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0xEE / 255.0, 0xF3 / 255.0, 0xFA / 255.0, 1.0])!,
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
        cg.drawLinearGradient(bgGrad, start: CGPoint(x: 60, y: 6), end: CGPoint(x: 60, y: 114), options: [])
    }
    cg.restoreGState()

    // 柔和外边框
    cg.addPath(bgPath)
    cg.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.08])!)
    cg.setLineWidth(1.0)
    cg.strokePath()

    // 2. 内部极简淡蓝画布 + 太阳圆点 + 两层几何山峰
    let innerRect = CGRect(x: 33, y: 35, width: 48, height: 48)
    let innerPath = CGPath(roundedRect: innerRect, cornerWidth: 9, cornerHeight: 9, transform: nil)
    cg.saveGState()
    cg.addPath(innerPath)
    cg.clip()

    cg.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 122 / 255.0, 1.0, 0.10])!)
    cg.fill(innerRect)

    // 圆点（太阳）
    cg.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 122 / 255.0, 1.0, 0.45])!)
    cg.fillEllipse(in: CGRect(x: 41, y: 43, width: 10, height: 10))

    // 后层山峰
    let mountainBack = CGMutablePath()
    mountainBack.move(to: CGPoint(x: 31, y: 78))
    mountainBack.addLine(to: CGPoint(x: 49, y: 58))
    mountainBack.addLine(to: CGPoint(x: 62, y: 71))
    mountainBack.addLine(to: CGPoint(x: 71, y: 62))
    mountainBack.addLine(to: CGPoint(x: 85, y: 78))
    mountainBack.addLine(to: CGPoint(x: 85, y: 86))
    mountainBack.addLine(to: CGPoint(x: 31, y: 86))
    mountainBack.closeSubpath()
    cg.addPath(mountainBack)
    cg.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 122 / 255.0, 1.0, 0.28])!)
    cg.fillPath()

    // 前层山峰
    let mountainFront = CGMutablePath()
    mountainFront.move(to: CGPoint(x: 46, y: 83))
    mountainFront.addLine(to: CGPoint(x: 66, y: 61))
    mountainFront.addLine(to: CGPoint(x: 85, y: 83))
    mountainFront.closeSubpath()
    cg.addPath(mountainFront)
    cg.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 122 / 255.0, 1.0, 0.42])!)
    cg.fillPath()
    cg.restoreGState()

    // 3. 品牌蓝渐变工具函数
    let blueColors = [
        CGColor(colorSpace: colorSpace, components: [0x22 / 255.0, 0x90 / 255.0, 1.0, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.0, 0x66 / 255.0, 0xE8 / 255.0, 1.0])!,
    ] as CFArray
    let blueGrad = CGGradient(colorsSpace: colorSpace, colors: blueColors, locations: [0, 1])!

    // 三角取景角框（小尺寸适当微调线宽保证清晰）
    let strokeWidth: CGFloat = pixelSize <= 32 ? 7.8 : 6.5
    let corners = CGMutablePath()
    // 左上角
    corners.move(to: CGPoint(x: 27, y: 47))
    corners.addArc(tangent1End: CGPoint(x: 27, y: 29), tangent2End: CGPoint(x: 53, y: 29), radius: 10)
    corners.addLine(to: CGPoint(x: 53, y: 29))
    // 左下角
    corners.move(to: CGPoint(x: 27, y: 71))
    corners.addArc(tangent1End: CGPoint(x: 27, y: 89), tangent2End: CGPoint(x: 49, y: 89), radius: 10)
    corners.addLine(to: CGPoint(x: 49, y: 89))
    // 右下角
    corners.move(to: CGPoint(x: 87, y: 65))
    corners.addArc(tangent1End: CGPoint(x: 87, y: 89), tangent2End: CGPoint(x: 65, y: 89), radius: 10)
    corners.addLine(to: CGPoint(x: 65, y: 89))

    let strokedCorners = corners.copy(
        strokingWithWidth: strokeWidth,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4
    )
    cg.saveGState()
    cg.addPath(strokedCorners)
    cg.clip()
    cg.drawLinearGradient(blueGrad, start: CGPoint(x: 24, y: 24), end: CGPoint(x: 92, y: 92), options: [])
    cg.restoreGState()

    // 4. 右上角品牌蓝图钉徽章
    let badgeRadius: CGFloat = pixelSize <= 32 ? 16.0 : 15.0
    let badgeRect = CGRect(x: 84 - badgeRadius, y: 34 - badgeRadius,
                           width: badgeRadius * 2, height: badgeRadius * 2)
    cg.saveGState()
    cg.addEllipse(in: badgeRect)
    cg.clip()
    cg.drawLinearGradient(blueGrad,
                          start: CGPoint(x: badgeRect.minX, y: badgeRect.minY),
                          end: CGPoint(x: badgeRect.maxX, y: badgeRect.maxY),
                          options: [])
    cg.restoreGState()

    // 白色圆头 + 斜向针脚
    let pinHeadR: CGFloat = pixelSize <= 32 ? 4.5 : 4.2
    cg.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!)
    cg.fillEllipse(in: CGRect(x: 86.5 - pinHeadR, y: 31.5 - pinHeadR,
                              width: pinHeadR * 2, height: pinHeadR * 2))
    cg.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!)
    cg.setLineWidth(pixelSize <= 32 ? 3.0 : 2.6)
    cg.setLineCap(.round)
    cg.move(to: CGPoint(x: 84, y: 34))
    cg.addLine(to: CGPoint(x: 77.5, y: 40.5))
    cg.strokePath()

    let cgImage = cg.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: pixelSize / scaleFactor, height: pixelSize / scaleFactor)
    return rep
}

let fileManager = FileManager.default
let repoRoot = URL(fileURLWithPath: fileManager.currentDirectoryPath)
let assetsDir = repoRoot.appendingPathComponent("Assets", isDirectory: true)
let iconsetDir = URL(fileURLWithPath: "/tmp/ClipinAppIcon-\(ProcessInfo.processInfo.processIdentifier).iconset", isDirectory: true)
let icnsURL = assetsDir.appendingPathComponent("AppIcon.icns")

try fileManager.createDirectory(at: assetsDir, withIntermediateDirectories: true)
try? fileManager.removeItem(at: iconsetDir)
try fileManager.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let specs: [(String, Int, Int)] = [
    ("icon_16x16.png", 16, 1),
    ("icon_16x16@2x.png", 32, 2),
    ("icon_32x32.png", 32, 1),
    ("icon_32x32@2x.png", 64, 2),
    ("icon_128x128.png", 128, 1),
    ("icon_128x128@2x.png", 256, 2),
    ("icon_256x256.png", 256, 1),
    ("icon_256x256@2x.png", 512, 2),
    ("icon_512x512.png", 512, 1),
    ("icon_512x512@2x.png", 1024, 2),
]

for (filename, size, scaleFactor) in specs {
    let rep = drawAppIcon(pixelSize: size, scaleFactor: scaleFactor)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try proc.run()
proc.waitUntilExit()

try? fileManager.removeItem(at: iconsetDir)

guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
print("Generated \(icnsURL.path)")
