import AppKit
import ClipinCore
import Darwin

/// 真实 App 自动化压测驱动：在独立临时目录中驱动真实 AppKit 窗口、图层与编解码管线，
/// 不接触用户真实剪切板、配置与历史文件，结束后自动清理并退出。
@MainActor
final class StressTestRunner {
    private let config: StressTestConfig
    private let auditMode: Bool
    private let tempRoot: URL
    private var peakMB: Double = 0

    init(config: StressTestConfig, auditMode: Bool = false) {
        self.config = config
        self.auditMode = auditMode
        self.tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipin-stress-\(UUID().uuidString)", isDirectory: true)
    }

    func run() {
        Task { @MainActor in
            defer {
                try? FileManager.default.removeItem(at: tempRoot)
            }
            if auditMode {
                await executeAuditSuite()
            } else {
                await executeAllStages()
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: - 专项审计压测（测试 A / B / C / D，每组 3 轮 + 静置供 leaks/heap 采样）

    private func executeAuditSuite() async {
        log("AUDIT_START pid=\(ProcessInfo.processInfo.processIdentifier)")
        await sleepMs(600)
        let base = sampleMemory()
        log("AUDIT_BASELINE footprint=\(fmt(base))MB")

        await auditTestA_ClipboardImages()
        await auditTestB_PinWindows()
        await auditTestC_MosaicCache()
        await auditTestD_UndoRedo()

        malloc_zone_pressure_relief(nil, 0)
        log("AUDIT_SETTLE_BEGIN footprint=\(fmt(sampleMemory()))MB")
        // 留出 8 秒静置窗口供外部脚本执行 leaks 与 heap 扫描。
        for sec in 1...8 {
            await sleepMs(1000)
            if sec == 4 || sec == 8 {
                log("AUDIT_SETTLE t=\(sec)s footprint=\(fmt(sampleMemory()))MB peak=\(fmt(peakMB))MB")
            }
        }
        log("AUDIT_DONE baseline=\(fmt(base))MB peak=\(fmt(peakMB))MB final=\(fmt(sampleMemory()))MB")
    }

    /// 测试 A：30 张混合尺寸图片（1080p / 2K / 4K）剪贴板历史，3 轮完整浏览与关闭。
    private func auditTestA_ClipboardImages() async {
        let storage = HistoryStorage(rootDirectory: tempRoot.appendingPathComponent("audit-a"))
        var settings = Settings()
        settings.historyLimit = 100
        let specs: [(Int, Int)] = [(1280, 720), (2560, 1440), (3840, 2160)]
        var items: [HistoryItem] = []
        let now = Date()
        for i in 0..<30 {
            let (w, h) = specs[i % specs.count]
            if let png = Self.makeSyntheticPNG(width: w, height: h, seed: 200 + i) {
                let hash = ContentHash.sha256Hex(png)
                _ = try? storage.storeImage(data: png, hash: hash)
                items.append(HistoryItem(
                    kind: .image, imageHash: hash,
                    pixelWidth: w, pixelHeight: h,
                    sourceAppName: "AuditA",
                    createdAt: now.addingTimeInterval(Double(-i * 10))))
            }
        }
        try? storage.save(items: items)
        let service = ClipboardHistoryService(settings: settings, storage: storage)
        malloc_zone_pressure_relief(nil, 0)
        await sleepMs(300)

        for round in 1...3 {
            let before = sampleMemory()
            var rPeak = before
            let start = CFAbsoluteTimeGetCurrent()
            var panel: HistoryPanelController? = HistoryPanelController(
                service: service, settings: settings,
                onChoose: { _ in }, onPin: { _ in },
                onSettingsChange: { _ in }, openSettings: {}, onClose: {})
            panel?.show()
            for _ in 0..<29 {
                panel?.driveNavigation(delta: 1)
                rPeak = max(rPeak, sampleMemory())
            }
            panel?.close()
            panel = nil
            malloc_zone_pressure_relief(nil, 0)
            await sleepMs(400)
            let after = sampleMemory()
            log("TEST_A round=\(round) images=30 elapsed=\(ClipinLog.elapsedMs(since: start))ms "
                + "before=\(fmt(before))MB peak=\(fmt(rPeak))MB after=\(fmt(after))MB")
        }
    }

    /// 测试 B：贴图窗口 10 / 20 / 30 张不同大图，逐个关闭，重复 3 轮。
    private func auditTestB_PinWindows() async {
        let pngs: [Data] = (0..<30).compactMap { idx in
            Self.makeSyntheticPNG(width: 1920, height: 1080, seed: 300 + idx)
        }
        let manager = PinManager()
        malloc_zone_pressure_relief(nil, 0)
        await sleepMs(300)

        for round in 1...3 {
            let before = sampleMemory()
            var rPeak = before
            let start = CFAbsoluteTimeGetCurrent()
            for (idx, png) in pngs.enumerated() {
                manager.pin(pngData: png)
                let cur = sampleMemory()
                rPeak = max(rPeak, cur)
                if idx + 1 == 10 || idx + 1 == 20 || idx + 1 == 30 {
                    log("TEST_B round=\(round) pins=\(idx + 1) footprint=\(fmt(cur))MB")
                }
            }
            let ids = manager.pins.map(\.id)
            for id in ids {
                manager.close(id: id)
            }
            malloc_zone_pressure_relief(nil, 0)
            await sleepMs(500)
            let after = sampleMemory()
            log("TEST_B round=\(round) closedAll elapsed=\(ClipinLog.elapsedMs(since: start))ms "
                + "before=\(fmt(before))MB peak=\(fmt(rPeak))MB after=\(fmt(after))MB")
        }
    }

    /// 测试 C：4K 图片添加 50 个马赛克区域并导出关闭，重复 3 轮。
    private func auditTestC_MosaicCache() async {
        guard let screen = NSScreen.main,
              let frozen = Self.makeSyntheticCGImage(width: 3840, height: 2160, seed: 400)
        else { return }
        let selection = CGRect(
            x: screen.frame.minX + 100, y: screen.frame.minY + 100,
            width: min(1400, screen.frame.width - 200),
            height: min(800, screen.frame.height - 200))
        let color = EditorPreferences().color
        malloc_zone_pressure_relief(nil, 0)
        await sleepMs(300)

        for round in 1...3 {
            let before = sampleMemory()
            var rPeak = before
            let start = CFAbsoluteTimeGetCurrent()
            var editor: EditorController? = EditorController(
                screen: screen, selection: selection, frozenCGImage: frozen,
                preferences: EditorPreferences(),
                onCopy: { _, _ in }, onPin: { _, _ in }, onSave: { _ in },
                onCancel: {}, onPreferencesChange: { _ in })
            editor?.show()
            if let e = editor {
                for i in 0..<50 {
                    let col = CGFloat(i % 10)
                    let row = CGFloat(i / 10)
                    let rect = CGRect(
                        x: selection.minX + 20 + col * 120,
                        y: selection.minY + 20 + row * 130,
                        width: 100, height: 100)
                    let ann = Annotation(
                        kind: .mosaic, rect: rect, color: color,
                        mosaicStrength: 12, mosaicStyle: i % 2 == 0 ? .pixel : .blur)
                    e.state.add(ann)
                    _ = e.mosaicImage(for: ann)
                    if i + 1 == 20 || i + 1 == 50 {
                        rPeak = max(rPeak, sampleMemory())
                        log("TEST_C round=\(round) mosaics=\(i + 1) footprint=\(fmt(sampleMemory()))MB")
                    }
                }
                _ = await e.completeSaveForStressTest()
            }
            editor = nil
            malloc_zone_pressure_relief(nil, 0)
            await sleepMs(500)
            let after = sampleMemory()
            log("TEST_C round=\(round) closed elapsed=\(ClipinLog.elapsedMs(since: start))ms "
                + "before=\(fmt(before))MB peak=\(fmt(rPeak))MB after=\(fmt(after))MB")
        }
    }

    /// 测试 D：100 次笔迹（每条 80 点）+ 50 次撤销 + 50 次重做，重复 3 轮。
    private func auditTestD_UndoRedo() async {
        guard let screen = NSScreen.main,
              let frozen = Self.makeSyntheticCGImage(width: 1920, height: 1080, seed: 500)
        else { return }
        let selection = CGRect(
            x: screen.frame.minX + 120, y: screen.frame.minY + 120,
            width: min(1000, screen.frame.width - 240),
            height: min(600, screen.frame.height - 240))
        let color = EditorPreferences().color
        malloc_zone_pressure_relief(nil, 0)
        await sleepMs(300)

        for round in 1...3 {
            let before = sampleMemory()
            var rPeak = before
            let start = CFAbsoluteTimeGetCurrent()
            var editor: EditorController? = EditorController(
                screen: screen, selection: selection, frozenCGImage: frozen,
                preferences: EditorPreferences(),
                onCopy: { _, _ in }, onPin: { _, _ in }, onSave: { _ in },
                onCancel: {}, onPreferencesChange: { _ in })
            editor?.show()
            if let e = editor {
                for i in 0..<100 {
                    let pts = (0..<80).map { j in
                        CGPoint(
                            x: selection.minX + 20 + CGFloat((i * 7 + j * 4) % 900),
                            y: selection.minY + 20 + CGFloat((i * 5 + j * 3) % 520))
                    }
                    let stroke = Annotation(kind: .brush, points: pts, color: color, lineWidth: 3)
                    e.state.add(stroke)
                }
                rPeak = max(rPeak, sampleMemory())
                for _ in 0..<50 { e.state.undo() }
                rPeak = max(rPeak, sampleMemory())
                for _ in 0..<50 { e.state.redo() }
                rPeak = max(rPeak, sampleMemory())
                e.close()
            }
            editor = nil
            malloc_zone_pressure_relief(nil, 0)
            await sleepMs(400)
            let after = sampleMemory()
            log("TEST_D round=\(round) strokes=100 undo=50 redo=50 elapsed=\(ClipinLog.elapsedMs(since: start))ms "
                + "before=\(fmt(before))MB peak=\(fmt(rPeak))MB after=\(fmt(after))MB")
        }
    }

    // MARK: - 常规压测

    private func executeAllStages() async {
        log("START historyRounds=\(config.historyRounds) editorRounds=\(config.editorRounds) "
            + "pinCount=\(config.pinCount) settleSeconds=\(config.settleSeconds)")

        await sleepMs(600)
        let baselineMB = sampleMemory()
        log("STAGE baseline footprint=\(fmt(baselineMB))MB")

        let historyResult = await runHistoryStress()
        log("STAGE history rounds=\(config.historyRounds) elapsed=\(historyResult.elapsedMs)ms "
            + "avg=\(fmt(historyResult.avgMs))ms peak=\(fmt(historyResult.peakMB))MB "
            + "after=\(fmt(historyResult.afterMB))MB")

        let editorResult = await runEditorStress()
        log("STAGE editor rounds=\(config.editorRounds) elapsed=\(editorResult.elapsedMs)ms "
            + "avg=\(fmt(editorResult.avgMs))ms avgPNG=\(editorResult.avgBytes / 1024)KB "
            + "peak=\(fmt(editorResult.peakMB))MB after=\(fmt(editorResult.afterMB))MB")

        let pinResult = await runPinStress()
        log("STAGE pin count=\(config.pinCount) elapsed=\(pinResult.elapsedMs)ms "
            + "peak=\(fmt(pinResult.peakMB))MB after=\(fmt(pinResult.afterMB))MB")

        malloc_zone_pressure_relief(nil, 0)
        for sec in 1...config.settleSeconds {
            await sleepMs(1000)
            let cur = sampleMemory()
            if sec == config.settleSeconds {
                let eval = StressMemoryEvaluation.evaluate(
                    baselineMB: baselineMB,
                    peakMB: peakMB,
                    finalMB: cur,
                    maxRetainedDeltaMB: 30.0)
                log("SUMMARY baseline=\(fmt(eval.baselineMB))MB peak=\(fmt(eval.peakMB))MB "
                    + "final=\(fmt(eval.finalMB))MB retainedDelta=\(fmt(eval.retainedDeltaMB))MB "
                    + "status=\(eval.passed ? "PASS" : "WARN")")
            }
        }
    }

    private struct StageMetrics {
        let elapsedMs: Int
        let avgMs: Double
        let peakMB: Double
        let afterMB: Double
        let avgBytes: Int
    }

    private func runHistoryStress() async -> StageMetrics {
        let storage = HistoryStorage(rootDirectory: tempRoot.appendingPathComponent("history"))
        var settings = Settings()
        settings.historyLimit = 300
        let samplePNGs = (0..<6).compactMap { idx in
            Self.makeSyntheticPNG(width: 2560, height: 1440, seed: idx)
        }
        let longText = String(repeating: "Clipin 压测超长文本内容验证流式预览截断与内存回收。", count: 3500)
        var seedItems: [HistoryItem] = []
        let now = Date()
        for i in 0..<200 {
            let created = now.addingTimeInterval(Double(-i * 30))
            if i % 10 == 0, !samplePNGs.isEmpty {
                let png = samplePNGs[(i / 10) % samplePNGs.count]
                let hash = ContentHash.sha256Hex(png)
                _ = try? storage.storeImage(data: png, hash: hash)
                seedItems.append(HistoryItem(
                    kind: .image, imageHash: hash,
                    pixelWidth: 2560, pixelHeight: 1440,
                    sourceAppName: "StressApp", createdAt: created))
            } else if i % 15 == 1 {
                seedItems.append(HistoryItem(
                    kind: .text, text: "\(i)-\(longText)",
                    sourceAppName: "StressEditor", createdAt: created))
            } else {
                seedItems.append(HistoryItem(
                    kind: .text, text: "Clipin stress item #\(i) — 正常长度剪切板文本",
                    sourceAppName: "Terminal", createdAt: created))
            }
        }
        try? storage.save(items: seedItems)
        let seededService = ClipboardHistoryService(settings: settings, storage: storage)

        var stagePeak = sampleMemory()
        let start = CFAbsoluteTimeGetCurrent()
        for round in 0..<config.historyRounds {
            var controller: HistoryPanelController? = HistoryPanelController(
                service: seededService, settings: settings,
                onChoose: { _ in }, onPin: { _ in },
                onSettingsChange: { _ in }, openSettings: {}, onClose: {})
            controller?.show()
            for _ in 0..<15 { controller?.driveNavigation(delta: 1) }
            if round % 5 == 0 {
                controller?.driveSearch("stress")
                controller?.driveSearch("")
            }
            stagePeak = max(stagePeak, sampleMemory())
            controller?.close()
            controller = nil
            await sleepMs(15)
        }
        let elapsed = ClipinLog.elapsedMs(since: start)
        malloc_zone_pressure_relief(nil, 0)
        await sleepMs(200)
        return StageMetrics(
            elapsedMs: elapsed, avgMs: Double(elapsed) / Double(config.historyRounds),
            peakMB: stagePeak, afterMB: sampleMemory(), avgBytes: 0)
    }

    private func runEditorStress() async -> StageMetrics {
        guard let screen = NSScreen.main,
              let frozen = Self.makeSyntheticCGImage(width: 3840, height: 2160, seed: 42)
        else {
            return StageMetrics(elapsedMs: 0, avgMs: 0, peakMB: sampleMemory(), afterMB: sampleMemory(), avgBytes: 0)
        }
        let selection = CGRect(
            x: screen.frame.minX + 120, y: screen.frame.minY + 120,
            width: min(1200, screen.frame.width - 240),
            height: min(720, screen.frame.height - 240))
        let color = EditorPreferences().color
        var stagePeak = sampleMemory()
        var totalBytes = 0
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<config.editorRounds {
            var controller: EditorController? = EditorController(
                screen: screen, selection: selection, frozenCGImage: frozen,
                preferences: EditorPreferences(),
                onCopy: { _, _ in }, onPin: { _, _ in }, onSave: { _ in },
                onCancel: {}, onPreferencesChange: { _ in })
            controller?.show()
            if let c = controller {
                let s = selection
                c.state.add(Annotation(
                    kind: .spotlight, rect: CGRect(x: s.minX + 60, y: s.minY + 60, width: 220, height: 140),
                    color: color, spotlightDimAlpha: 0.55))
                c.state.add(Annotation(
                    kind: .mosaic, rect: CGRect(x: s.minX + 360, y: s.minY + 80, width: 180, height: 100),
                    color: color, mosaicStrength: 12, mosaicStyle: .pixel))
                c.state.add(Annotation(
                    kind: .mosaic, rect: CGRect(x: s.minX + 360, y: s.minY + 220, width: 180, height: 100),
                    color: color, mosaicStrength: 12, mosaicStyle: .blur))
                c.view?.needsDisplay = true
                c.view?.displayIfNeeded()
                stagePeak = max(stagePeak, sampleMemory())
                if let png = await c.completeSaveForStressTest() { totalBytes += png.count }
            }
            controller = nil
            stagePeak = max(stagePeak, sampleMemory())
            await sleepMs(20)
        }
        let elapsed = ClipinLog.elapsedMs(since: start)
        malloc_zone_pressure_relief(nil, 0)
        await sleepMs(250)
        return StageMetrics(
            elapsedMs: elapsed, avgMs: Double(elapsed) / Double(config.editorRounds),
            peakMB: stagePeak, afterMB: sampleMemory(),
            avgBytes: totalBytes / max(1, config.editorRounds))
    }

    private func runPinStress() async -> StageMetrics {
        let manager = PinManager()
        var stagePeak = sampleMemory()
        let start = CFAbsoluteTimeGetCurrent()
        for idx in 0..<config.pinCount {
            if let png = Self.makeSyntheticPNG(width: 1280, height: 720, seed: 100 + idx) {
                manager.pin(pngData: png)
            }
            stagePeak = max(stagePeak, sampleMemory())
            await sleepMs(25)
        }
        for pin in manager.pins { manager.toggleShadow(id: pin.id) }
        stagePeak = max(stagePeak, sampleMemory())
        await sleepMs(100)
        manager.closeAll()
        let elapsed = ClipinLog.elapsedMs(since: start)
        malloc_zone_pressure_relief(nil, 0)
        await sleepMs(250)
        return StageMetrics(
            elapsedMs: elapsed, avgMs: Double(elapsed) / Double(config.pinCount),
            peakMB: stagePeak, afterMB: sampleMemory(), avgBytes: 0)
    }

    // MARK: - 工具方法

    private func sampleMemory() -> Double {
        let mb = Self.currentFootprintMB()
        peakMB = max(peakMB, mb)
        return mb
    }

    private static func currentFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    private static func makeSyntheticCGImage(width: Int, height: Int, seed: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let r = CGFloat((seed * 53) % 200 + 30) / 255.0
        let g = CGFloat((seed * 97) % 200 + 30) / 255.0
        let b = CGFloat((seed * 131) % 200 + 30) / 255.0
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 1 - r, green: 1 - g, blue: 1 - b, alpha: 0.6)
        ctx.fill(CGRect(x: width / 6, y: height / 6, width: width / 2, height: height / 2))
        return ctx.makeImage()
    }

    private static func makeSyntheticPNG(width: Int, height: Int, seed: Int) -> Data? {
        autoreleasepool {
            guard let cg = makeSyntheticCGImage(width: width, height: height, seed: seed) else {
                return nil
            }
            let rep = NSBitmapImageRep(cgImage: cg)
            return rep.representation(using: .png, properties: [:])
        }
    }

    private func sleepMs(_ ms: UInt64) async {
        try? await Task.sleep(nanoseconds: ms * 1_000_000)
    }

    private func fmt(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private func log(_ line: String) {
        print("[CLIPIN-STRESS] \(line)")
        fflush(stdout)
    }
}
