import AppKit
import ClipinCore
import Darwin
import Testing
@testable import ClipinApp

@Suite("EditorToolbar & Canvas UI", .serialized)
@MainActor
struct EditorToolbarAndCanvasUITests {

    private static func makeSyntheticCGImage(width: Int = 1200, height: Int = 800) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo)!
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    @Test("工具栏全量切换工具与子样式：按钮常驻 wantsLayer、第二行正确显隐、控件不越界")
    func toolbarAllToolsKeepLayerAndStayInBounds() {
        UITestSupport.ensureAppReady()
        let toolbar = EditorToolbarPanel()
        defer { toolbar.close() }

        guard let surface = toolbar.contentView else {
            Issue.record("EditorToolbarPanel 缺少 contentView")
            return
        }

        var state = EditorState()
        var prefs = EditorPreferences()

        // 选择工具隐藏第二行
        state.currentTool = .select
        toolbar.refresh(state: state, preferences: prefs)
        #expect(!toolbar.showsSecondRow)
        #expect(toolbar.toolbarSize.height == EditorToolbarPanel.rowOneHeight)

        // 遍历全部工具与子样式
        let tools: [EditorTool] = [.rectangle, .ellipse, .arrow, .brush, .text, .badge, .mosaic]
        for tool in tools {
            state.currentTool = tool
            if tool == .ellipse { prefs.shapeKind = .spotlight }
            if tool == .rectangle { prefs.shapeKind = .roundedRectangle }
            if tool == .arrow { prefs.arrowStyle = .wavy }
            if tool == .mosaic { prefs.mosaicStyle = .blur }
            toolbar.refresh(state: state, preferences: prefs)

            #expect(toolbar.showsSecondRow)
            #expect(toolbar.toolbarSize.height == EditorToolbarPanel.rowOneHeight + EditorToolbarPanel.rowTwoHeight)

            let visibleButtons = surface.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
            #expect(!visibleButtons.isEmpty)
            for button in visibleButtons {
                #expect(button.wantsLayer, "按钮应常驻 wantsLayer 避免反复销毁重建 CALayer")
                #expect(UITestSupport.isWithinBounds(button.frame, outer: surface.bounds))
            }
        }
    }

    @Test("参数滑杆高速拖动防抖不立即写盘，关闭编辑器时精准落盘 1 次")
    func parameterSliderDebouncesAndFlushesOnClose() {
        UITestSupport.ensureAppReady()
        guard let screen = NSScreen.main else { return }
        let selection = CGRect(
            x: screen.frame.minX + 80, y: screen.frame.minY + 80,
            width: 600, height: 400)
        var saveCount = 0
        var lastSavedWidth: CGFloat = 0

        let controller = EditorController(
            screen: screen,
            selection: selection,
            frozenCGImage: Self.makeSyntheticCGImage(),
            preferences: EditorPreferences(),
            onCopy: { _, _ in },
            onPin: { _, _ in },
            onSave: { _ in },
            onCancel: {},
            onPreferencesChange: { prefs in
                saveCount += 1
                lastSavedWidth = prefs.lineWidth
            })

        controller.state.currentTool = .brush
        for step in 1...20 {
            controller.applyParameter(CGFloat(step) * 0.5)
        }
        // 高速拖动期间零立即磁盘写入
        #expect(saveCount == 0)

        controller.close()
        #expect(saveCount == 1)
        #expect(lastSavedWidth == 10.0)
    }

    @Test("划线、矩形与重叠聚光灯全部走矢量层，零位图画布分配")
    func vectorStrokesAndOverlappingSpotlightsAllocateZeroRasterCanvas() {
        UITestSupport.ensureAppReady()
        guard let screen = NSScreen.main else { return }
        let selection = CGRect(
            x: screen.frame.minX + 60, y: screen.frame.minY + 60,
            width: 900, height: 600)

        let controller = EditorController(
            screen: screen,
            selection: selection,
            frozenCGImage: Self.makeSyntheticCGImage(),
            preferences: EditorPreferences(),
            onCopy: { _, _ in },
            onPin: { _, _ in },
            onSave: { _ in },
            onCancel: {},
            onPreferencesChange: { _ in })
        defer { controller.close() }

        let view = EditorView(screen: screen, frozenCGImage: Self.makeSyntheticCGImage())
        view.controller = controller
        controller.view = view

        let color = AnnotationColor(red: 1, green: 0.2, blue: 0.2)
        for idx in 0..<20 {
            let offset = CGFloat(idx * 10)
            controller.state.add(Annotation(
                kind: .brush,
                points: [
                    CGPoint(x: selection.minX + 20 + offset, y: selection.minY + 20),
                    CGPoint(x: selection.minX + 120 + offset, y: selection.minY + 200),
                ],
                color: color, lineWidth: 3))
        }
        controller.state.add(Annotation(
            kind: .arrow,
            points: [
                CGPoint(x: selection.minX + 40, y: selection.minY + 40),
                CGPoint(x: selection.minX + 300, y: selection.minY + 260),
            ],
            color: color, lineWidth: 3, arrowStyle: .wavy))
        // 添加两个互相重叠的聚光灯
        controller.state.add(Annotation(
            kind: .spotlight,
            rect: CGRect(x: selection.minX + 100, y: selection.minY + 100, width: 220, height: 160),
            color: color, spotlightDimAlpha: 0.55))
        controller.state.add(Annotation(
            kind: .spotlight,
            rect: CGRect(x: selection.minX + 200, y: selection.minY + 150, width: 220, height: 160),
            color: color, spotlightDimAlpha: 0.55))

        view.updateLayer()
        #expect(view.visibleRasterCanvasFramesForTesting.isEmpty)
    }

    @Test("马赛克与文字仅按最小包围盒分配位图，关闭编辑器自动清理文字输入框")
    func rasterAnnotationsUseMinimalBoundsAndCloseCleansTextField() {
        UITestSupport.ensureAppReady()
        guard let screen = NSScreen.main else { return }
        let selection = CGRect(
            x: screen.frame.minX + 60, y: screen.frame.minY + 60,
            width: 900, height: 600)

        let controller = EditorController(
            screen: screen,
            selection: selection,
            frozenCGImage: Self.makeSyntheticCGImage(),
            preferences: EditorPreferences(),
            onCopy: { _, _ in },
            onPin: { _, _ in },
            onSave: { _ in },
            onCancel: {},
            onPreferencesChange: { _ in })

        let view = EditorView(screen: screen, frozenCGImage: Self.makeSyntheticCGImage())
        view.controller = controller
        controller.view = view

        controller.state.add(Annotation(
            kind: .mosaic,
            rect: CGRect(x: selection.minX + 40, y: selection.minY + 40, width: 120, height: 60),
            mosaicStrength: 12, mosaicStyle: .pixel))
        controller.state.add(Annotation(
            kind: .text,
            rect: CGRect(x: selection.minX + 300, y: selection.minY + 200, width: 80, height: 24),
            text: "标注", color: AnnotationColor(red: 1, green: 0, blue: 0)))

        view.updateLayer()
        let frames = view.visibleRasterCanvasFramesForTesting
        #expect(frames.count == 2)
        for frame in frames {
            #expect(frame.width < 200)
            #expect(frame.height < 120)
        }

        // 打开文字编辑框后直接关闭编辑器，应彻底清理 textField
        controller.beginTextEditing(at: CGPoint(x: selection.minX + 100, y: selection.minY + 100))
        #expect(controller.textField != nil)
        controller.close()
        #expect(controller.textField == nil)
    }

    @Test("工具栏高频切换与大选区划线/重叠聚光灯内存增量受控")
    func toolbarAndVectorDrawingMemoryBudget() {
        UITestSupport.ensureAppReady()
        guard let screen = NSScreen.main else { return }

        func footprintMB() -> Double {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return kr == KERN_SUCCESS ? Double(info.phys_footprint) / (1024 * 1024) : 0
        }

        // 1. 单独测工具栏创建 + 高频切工具 70 次 + 滑杆 100 次
        let beforeToolbar = footprintMB()
        let toolbar = EditorToolbarPanel()
        var state = EditorState()
        let prefs = EditorPreferences()
        let tools: [EditorTool] = [.select, .rectangle, .ellipse, .arrow, .brush, .text, .badge, .mosaic]
        for _ in 0..<10 {
            for tool in tools {
                state.currentTool = tool
                toolbar.refresh(state: state, preferences: prefs)
            }
        }
        let afterToolbar = footprintMB()
        let toolbarDelta = max(0, afterToolbar - beforeToolbar)

        // 2. 测大选区 50 条画笔 + 10 条波浪箭头 + 4 个重叠聚光灯（纯矢量层）
        let selection = CGRect(
            x: screen.frame.minX + 40, y: screen.frame.minY + 40,
            width: min(1400, screen.frame.width - 80),
            height: min(900, screen.frame.height - 80))
        let frozen = Self.makeSyntheticCGImage(width: 1400, height: 900)
        let controller = EditorController(
            screen: screen,
            selection: selection,
            frozenCGImage: frozen,
            preferences: prefs,
            onCopy: { _, _ in },
            onPin: { _, _ in },
            onSave: { _ in },
            onCancel: {},
            onPreferencesChange: { _ in })
        let view = EditorView(screen: screen, frozenCGImage: frozen)
        view.controller = controller
        controller.view = view

        let beforeDraw = footprintMB()
        let color = AnnotationColor(red: 1, green: 0.2, blue: 0.2)
        for i in 0..<50 {
            let y = selection.minY + CGFloat((i % 25) * 20 + 20)
            let pts = (0..<30).map { step in
                CGPoint(x: selection.minX + CGFloat(step * 25 + 20), y: y + sin(CGFloat(step)) * 12)
            }
            controller.state.add(Annotation(kind: .brush, points: pts, color: color, lineWidth: 3))
        }
        for i in 0..<10 {
            controller.state.add(Annotation(
                kind: .arrow,
                points: [
                    CGPoint(x: selection.minX + 40, y: selection.minY + CGFloat(i * 40 + 20)),
                    CGPoint(x: selection.minX + 600, y: selection.minY + CGFloat(i * 40 + 80)),
                ],
                color: color, lineWidth: 3, arrowStyle: .wavy))
        }
        for i in 0..<4 {
            controller.state.add(Annotation(
                kind: .spotlight,
                rect: CGRect(
                    x: selection.minX + CGFloat(80 + i * 90),
                    y: selection.minY + CGFloat(80 + i * 50),
                    width: 260, height: 180),
                color: color, spotlightDimAlpha: 0.55))
        }
        view.updateLayer()
        CATransaction.flush()
        let afterDraw = footprintMB()
        let drawDelta = max(0, afterDraw - beforeDraw)

        toolbar.orderOut(nil)
        toolbar.contentView = nil
        toolbar.close()
        controller.close()
        malloc_zone_pressure_relief(nil, 0)
        let afterClose = footprintMB()

        print(String(
            format: "[TOOLBAR-MEM] beforeToolbar=%.2fMB afterToolbar=%.2fMB (+%.2fMB) | vectorDraw(+50brush+10wavy+4overlapSpot)=+%.2fMB | afterClose=%.2fMB",
            beforeToolbar, afterToolbar, toolbarDelta, drawDelta, afterClose))

        #expect(view.visibleRasterCanvasFramesForTesting.isEmpty)
        #expect(toolbarDelta < 10.0)
        #expect(drawDelta < 15.0)
    }
}
