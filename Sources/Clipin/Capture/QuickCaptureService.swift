import AppKit
import ClipinCore
// CI 的旧版 SDK 中 ScreenCaptureKit 类型未标注 Sendable，
// @preconcurrency 把相关并发错误降为警告（新版 SDK 无此问题）。
@preconcurrency import ScreenCaptureKit

/// 快速截图：框选松开 → ScreenCaptureKit 按实际像素截取 →
/// 复制 PNG 到剪切板（M1 历史自动记录）→ 自动保存开启时存一份 PNG。
/// 覆盖层与截取资源按需创建、完成释放。
@MainActor
final class QuickCaptureService {
    private let settingsProvider: () -> Settings
    /// 快速截图完成回调（选区、导出 PNG），供随后贴图回原位。
    private let onCapture: (CGRect, Data) -> Void
    private var overlay: CaptureOverlayController?
    private var capturing = false

    init(
        settingsProvider: @escaping () -> Settings,
        onCapture: @escaping (CGRect, Data) -> Void = { _, _ in }
    ) {
        self.settingsProvider = settingsProvider
        self.onCapture = onCapture
    }

    func start() {
        guard overlay == nil, !capturing else { return }
        guard ScreenCapturePermission.isGranted else {
            ScreenCapturePermission.requestAndGuide()
            return
        }
        let overlay = CaptureOverlayController(
            onFinish: { [weak self] selection, screen in
                self?.overlay = nil
                self?.capture(selection: selection, screen: screen)
            },
            onCancel: { [weak self] in
                self?.overlay = nil
            })
        self.overlay = overlay
        overlay.show()
    }

    private func capture(selection: CGRect, screen: NSScreen) {
        capturing = true
        Task { @MainActor [weak self] in
            defer { self?.capturing = false }
            guard let self else { return }
            do {
                let pngData = try await Self.capturePNG(selection: selection, screen: screen)
                onCapture(selection, pngData)
                PNGExport.copyToPasteboard(pngData)
                if let message = PNGExport.autoSave(pngData, settings: settingsProvider()) {
                    PNGExport.presentAlert(title: "已复制，未自动保存", message: message)
                }
            } catch {
                PNGExport.presentAlert(
                    title: "截图失败",
                    message: "未能完成截图，请确认屏幕录制权限后重试。")
            }
        }
    }

    /// 覆盖层已在截取前关闭，不会出现在截图里。
    static func capturePNG(selection: CGRect, screen: NSScreen) async throws -> Data {
        let image = try await captureImage(selection: selection, screen: screen)
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw CaptureError.pngEncodingFailed
        }
        return png
    }

    /// 按选区实际像素截取 CGImage（M3 冻结帧以整屏 frame 调用）。
    static func captureImage(selection: CGRect, screen: NSScreen) async throws -> CGImage {
        let content = try await SCShareableContent.current
        guard let displayID = screen.displayID,
              let display = content.displays.first(where: { $0.displayID == displayID })
        else {
            throw CaptureError.displayNotFound
        }
        // 排除 Clipin 自己的窗口（贴图/工具栏/阴影），截图不带它们。
        let ownWindows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier
                == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(
            display: display, excludingWindows: ownWindows)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CaptureCoordinateConverter.sourceRect(
            selection: selection, screenFrame: screen.frame)
        let pixelSize = CaptureMetrics.pixelSize(
            of: selection, scale: screen.backingScaleFactor)
        configuration.width = pixelSize.width
        configuration.height = pixelSize.height
        configuration.showsCursor = false
        configuration.captureResolution = .best

        return try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration)
    }

    enum CaptureError: Error {
        case displayNotFound
        case pngEncodingFailed
    }
}

extension NSScreen {
    /// 对应 CGDirectDisplayID，用于匹配 ScreenCaptureKit 的 SCDisplay。
    var displayID: CGDirectDisplayID? {
        guard let number = deviceDescription[
            NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        return CGDirectDisplayID(number.uint32Value)
    }
}
