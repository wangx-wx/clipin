import AppKit
import ClipinCore
import ImageIO

/// 剪切板变化内容。图片统一转 PNG 数据，尺寸为实际像素。
enum ClipboardContent {
    case text(String)
    case image(data: Data, pixelWidth: Int, pixelHeight: Int)
}

/// 轮询 NSPasteboard.changeCount（500ms 只比对整数），变化才读取内容。
/// 敏感/临时类型（密码管理器标记）直接跳过；自己写回的变更不重复记录。
@MainActor
final class ClipboardMonitor {
    private let pasteboard = NSPasteboard.general
    private var timer: Timer?
    private var lastChangeCount: Int
    private let onContent: (ClipboardContent, String?) -> Void

    init(onContent: @escaping (ClipboardContent, String?) -> Void) {
        self.onContent = onContent
        lastChangeCount = pasteboard.changeCount
    }

    func start() {
        guard timer == nil else { return }
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        // common 模式保证菜单/面板打开期间也继续监听。
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// 自己写回剪切板后调用，避免把回拷内容当新复制重复记录。
    func noteSelfWrite() {
        lastChangeCount = pasteboard.changeCount
    }

    private func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        let types = (pasteboard.types ?? []).map(\.rawValue)
        guard !PasteboardSensitivity.isSensitive(types: types) else { return }

        let sourceAppName = NSWorkspace.shared.frontmostApplication?.localizedName

        // 图片优先：截图工具通常同时放图片与文字占位，图片才是本体。
        if let image = readImage() {
            onContent(image, sourceAppName)
            return
        }
        // 富文本只取纯文字；文件/文件夹路径 v1 不记录（无纯文字类型则跳过）。
        if let text = pasteboard.string(forType: .string) {
            onContent(.text(text), sourceAppName)
        }
    }

    private func readImage() -> ClipboardContent? {
        autoreleasepool {
            if let png = pasteboard.data(forType: .png),
               let size = Self.pixelSize(of: png) {
                return .image(data: png, pixelWidth: size.width, pixelHeight: size.height)
            }
            if let tiff = pasteboard.data(forType: .tiff),
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                return .image(data: png, pixelWidth: rep.pixelsWide, pixelHeight: rep.pixelsHigh)
            }
            return nil
        }
    }

    /// 仅解析 ImageIO 文件头属性取像素尺寸，避免复制大图时完整解码整张图片。
    private static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        return (width, height)
    }
}
