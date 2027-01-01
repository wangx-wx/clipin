import AppKit
import Darwin
import QuartzCore
import ClipinCore

/// 自定义截图编辑器：冻结帧 + 选区调整 + 标注 + 工具栏。
/// 按需创建、关闭释放；完成动作（复制/保存/取消）回调服务层。
@MainActor
final class EditorController: NSObject, NSTextFieldDelegate {
    var selection: CGRect
    var state = EditorState()
    var draft: Annotation?
    private(set) var toolbarPlacement: ToolbarPlacementKind = .above

    let screen: NSScreen
    private let frozenCGImage: CGImage
    /// 底图所在 frame：截图编辑为整屏，贴图编辑为贴图 frame。
    let baseFrame: CGRect
    /// 贴图编辑时锁定选区：不能拖边/移动选区，标注范围即贴图本身。
    let lockSelection: Bool
    /// 导出倍率：截图编辑为屏幕 backingScale；贴图编辑为
    /// 原图像素宽 ÷ 贴图显示宽，缩放过的贴图编辑后像素不丢。
    let exportScale: CGFloat
    var preferences: EditorPreferences
    private let onCopy: (Data, CGRect) -> Void
    private let onPin: (Data, CGRect) -> Void
    private let onSave: (Data) -> Void
    private let onCancel: () -> Void
    private let onPreferencesChange: (EditorPreferences) -> Void

    var window: EditorWindow?
    var view: EditorView?
    private var reusedWindow: EditorWindow?
    private var toolbar: EditorToolbarPanel?
    private var lastToolbarSize: CGSize = .zero
    private let mosaicCache = NSCache<NSUUID, NSImage>()
    private var preferencesSaveWorkItem: DispatchWorkItem?
    private var closed = false

    private enum DragMode {
        case none
        case resizing(SelectionHandle)
        case movingSelection(start: CGPoint, origin: CGRect)
        case movingAnnotation(id: UUID, last: CGPoint)
        case drawing(start: CGPoint)
        case stroking
    }
    private var dragMode: DragMode = .none

    var textField: NSTextField?
    var editingTextID: UUID?
    var editingTextOrigin: CGPoint = .zero

    init(
        screen: NSScreen,
        selection: CGRect,
        frozenCGImage: CGImage,
        preferences: EditorPreferences,
        onCopy: @escaping (Data, CGRect) -> Void,
        onPin: @escaping (Data, CGRect) -> Void,
        onSave: @escaping (Data) -> Void,
        onCancel: @escaping () -> Void,
        onPreferencesChange: @escaping (EditorPreferences) -> Void,
        baseFrame: CGRect? = nil,
        lockSelection: Bool = false,
        exportScale: CGFloat? = nil,
        reusedWindow: EditorWindow? = nil
    ) {
        self.screen = screen
        self.selection = selection
        self.frozenCGImage = frozenCGImage
        self.baseFrame = baseFrame ?? screen.frame
        self.lockSelection = lockSelection
        self.exportScale = exportScale ?? screen.backingScaleFactor
        self.preferences = preferences
        self.onCopy = onCopy
        self.onPin = onPin
        self.onSave = onSave
        self.onCancel = onCancel
        self.onPreferencesChange = onPreferencesChange
        self.reusedWindow = reusedWindow
        super.init()
        mosaicCache.countLimit = 24
        mosaicCache.totalCostLimit = 24 * 1024 * 1024
        state.currentColor = preferences.color
        state.currentTool = .select
    }

    func show() {
        let view = EditorView(screen: screen, frozenCGImage: frozenCGImage)
        view.controller = self
        view.installFrozenLayer(baseFrame: baseFrame)
        self.view = view

        let toolbar = EditorToolbarPanel()
        wireToolbar(toolbar)
        self.toolbar = toolbar

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let window: EditorWindow
        if let existing = reusedWindow {
            reusedWindow = nil
            window = existing
            window.onKeyDown = { [weak self] event in
                self?.handleKey(event) ?? false
            }
            window.contentView = view
            // 冻结帧已截取完毕，此时再激活窗口以支持快捷键与文字输入法。
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
        } else {
            window = EditorWindow(screen: screen, contentView: view)
            window.onKeyDown = { [weak self] event in
                self?.handleKey(event) ?? false
            }
            view.displayIfNeeded()
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
        }
        self.window = window
        refreshToolbar(animated: false)
        toolbar.orderFrontRegardless()
        view.displayIfNeeded()
        toolbar.displayIfNeeded()
        CATransaction.commit()
        CATransaction.flush()
        NSCursor.crosshair.set()
    }

    func close() {
        guard !closed else { return }
        closed = true
        removeTextField(); flushPendingPreferencesSave()
        NSColorPanel.shared.setTarget(nil)
        if NSColorPanel.shared.isVisible {
            NSColorPanel.shared.orderOut(nil)
        }
        view?.releaseSurface()
        toolbar?.orderOut(nil)
        toolbar?.contentView = nil
        toolbar?.close()
        toolbar = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window?.close()
        window = nil
        view = nil
        mosaicCache.removeAllObjects()
        draft = nil
        CATransaction.flush()
        Self.scheduleMemoryRelief()
    }

    func cancel() {
        guard !closed else { return }
        close()
        onCancel()
    }

    // MARK: - 工具栏

    private func wireToolbar(_ toolbar: EditorToolbarPanel) {
        toolbar.onTool = { [weak self] tool in
            self?.state.currentTool = tool
            self?.refreshToolbar(animated: false)
            self?.view?.needsDisplay = true
        }
        toolbar.onColor = { [weak self] color in
            self?.applyColor(color)
        }
        toolbar.onCustomColor = { [weak self] in
            self?.openColorPanel()
        }
        toolbar.onParameter = { [weak self] value in
            self?.applyParameter(value)
        }
        toolbar.onShapeKind = { [weak self] kind in
            self?.applyShapeKind(kind)
        }
        toolbar.onArrowStyle = { [weak self] style in
            self?.applyArrowStyle(style)
        }
        toolbar.onMosaicStyle = { [weak self] style in
            self?.applyMosaicStyle(style)
        }
        toolbar.onUndo = { [weak self] in self?.performUndo() }
        toolbar.onRedo = { [weak self] in self?.performRedo() }
        toolbar.onCopy = { [weak self] in self?.finishCopy() }
        toolbar.onPin = { [weak self] in self?.finishPin() }
        toolbar.onSave = { [weak self] in self?.finishSave() }
    }

    func refreshToolbar(animated: Bool) {
        guard let toolbar else { return }
        toolbar.refresh(state: state, preferences: preferences)
        let result = ToolbarPlacement.frame(
            selection: selection, toolbarSize: toolbar.toolbarSize, in: screen.frame)
        toolbarPlacement = result.placement
        let sizeChanged = toolbar.toolbarSize != lastToolbarSize
        lastToolbarSize = toolbar.toolbarSize
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                toolbar.animator().setFrame(result.frame, display: true)
            }
        } else {
            toolbar.setFrame(result.frame, display: true)
        }
        if sizeChanged {
            toolbar.invalidateShadow()
        }
        view?.needsDisplay = true
    }

    /// 移动选区期间仅更新工具栏位置，不重刷 18 个按钮、色点与子行布局。
    private func repositionToolbar() {
        guard let toolbar else { return }
        let result = ToolbarPlacement.frame(
            selection: selection, toolbarSize: toolbar.toolbarSize, in: screen.frame)
        toolbarPlacement = result.placement
        if toolbar.frame.origin != result.frame.origin {
            toolbar.setFrameOrigin(result.frame.origin)
        }
        view?.needsDisplay = true
    }

    /// 滑杆连续拖动时防抖落盘（250ms），避免每动 1 像素就原子写盘卡顿主线程。
    private func schedulePreferencesSave() {
        preferencesSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.preferencesSaveWorkItem = nil
                self.onPreferencesChange(self.preferences)
            }
        }
        preferencesSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func flushPendingPreferencesSave() {
        guard let item = preferencesSaveWorkItem else { return }
        item.cancel(); preferencesSaveWorkItem = nil; onPreferencesChange(preferences)
    }

    private func applyColor(_ color: AnnotationColor) {
        state.currentColor = color
        preferences.color = color
        onPreferencesChange(preferences)
        refreshToolbar(animated: false)
    }

    private func applyShapeKind(_ kind: ShapeKind) {
        preferences.shapeKind = kind
        state.currentTool = kind == .spotlight ? .ellipse : .rectangle
        onPreferencesChange(preferences); refreshToolbar(animated: false)
    }

    private func applyArrowStyle(_ style: ArrowStyle) {
        preferences.arrowStyle = style; state.currentTool = .arrow
        onPreferencesChange(preferences); refreshToolbar(animated: false)
    }

    private func applyMosaicStyle(_ style: MosaicStyle) {
        preferences.mosaicStyle = style; state.currentTool = .mosaic
        onPreferencesChange(preferences); refreshToolbar(animated: false)
    }

    private func openColorPanel() {
        let panel = NSColorPanel.shared
        panel.color = state.currentColor.nsColor
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.level = NSWindow.Level(
            rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        panel.orderFront(nil)
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        applyColor(AnnotationColor(sender.color))
    }

    func applyParameter(_ value: CGFloat) {
        switch state.currentTool {
        case .rectangle, .ellipse:
            if preferences.shapeKind == .spotlight {
                preferences.spotlightDimAlpha = value
            } else {
                preferences.lineWidth = value
            }
        case .arrow, .brush:
            preferences.lineWidth = value
        case .text:
            preferences.fontSize = value
        case .badge:
            preferences.badgeSize = value
        case .mosaic:
            preferences.mosaicStrength = value
        case .select:
            break
        }
        schedulePreferencesSave()
    }

    // MARK: - 鼠标交互

    func mouseDown(at point: CGPoint, clickCount: Int) {
        if textField != nil {
            commitTextEditing()
        }
        let handle = lockSelection
            ? (selection.contains(point) ? SelectionHandle.inside : .outside)
            : SelectionGeometry.hitTest(point, in: selection)
        switch handle {
        case .top, .bottom, .left, .right,
             .topLeft, .topRight, .bottomLeft, .bottomRight:
            dragMode = .resizing(handle)
            return
        default:
            break
        }

        if clickCount == 2,
           let hit = state.hitTest(point), hit.kind == .text {
            state.selectedID = hit.id
            beginTextEditing(existing: hit)
            refreshToolbar(animated: false)
            return
        }

        switch state.currentTool {
        case .select:
            if let hit = state.hitTest(point) {
                state.selectedID = hit.id
                if hit.canMove {
                    state.beginContinuousEdit()
                    dragMode = .movingAnnotation(id: hit.id, last: point)
                }
            } else if handle == .inside && !lockSelection {
                state.selectedID = nil
                dragMode = .movingSelection(start: point, origin: selection)
            } else {
                state.selectedID = nil
            }
        case .badge:
            guard selection.contains(point) else { return }
            let badge = state.makeBadge(at: point, size: preferences.badgeSize)
            state.add(badge)
        case .text:
            guard selection.contains(point) else { return }
            beginTextEditing(at: point)
        case .rectangle, .ellipse, .arrow, .mosaic:
            guard selection.contains(point) else { return }
            dragMode = .drawing(start: point)
            draft = makeDraft(from: point, to: point)
        case .brush:
            guard selection.contains(point) else { return }
            dragMode = .stroking
            draft = makeStrokeDraft(points: [point])
        }
        refreshToolbar(animated: false)
    }

    func mouseDragged(to point: CGPoint) {
        switch dragMode {
        case .none:
            break
        case .resizing(let handle):
            // 拖边期间工具栏冻结，松开后平滑跟随。
            selection = SelectionGeometry.resized(
                selection, edge: handle, to: point, in: screen.frame)
            view?.needsDisplay = true
        case .movingSelection(let start, let origin):
            let delta = CGSize(
                width: point.x - start.x, height: point.y - start.y)
            selection = SelectionGeometry.moved(origin, by: delta, in: screen.frame)
            repositionToolbar()
        case .movingAnnotation(let id, let last):
            let delta = CGSize(width: point.x - last.x, height: point.y - last.y)
            state.moveContinuously(id: id, by: delta)
            dragMode = .movingAnnotation(id: id, last: point)
            view?.needsDisplay = true
        case .drawing(let start):
            draft = makeDraft(from: start, to: point)
            view?.needsDisplay = true
        case .stroking:
            guard var current = draft else { return }
            if let last = current.points.last,
               hypot(point.x - last.x, point.y - last.y) < 1.5 {
                return
            }
            current.points.append(point)
            draft = current
            view?.needsDisplay = true
        }
    }

    func mouseUp(at point: CGPoint) {
        if !lockSelection {
            selection = CaptureMetrics.snapped(
                selection, scale: screen.backingScaleFactor)
        }
        switch dragMode {
        case .resizing:
            refreshToolbar(animated: true)
        case .drawing, .stroking:
            if let draft, isMeaningful(draft) {
                state.add(draft)
            }
            draft = nil
            refreshToolbar(animated: false)
        case .movingAnnotation, .movingSelection, .none:
            refreshToolbar(animated: false)
        }
        dragMode = .none
        view?.needsDisplay = true
    }

    private func isMeaningful(_ annotation: Annotation) -> Bool {
        switch annotation.kind {
        case .brush:
            return annotation.points.count >= 2
        case .mosaic:
            return annotation.points.isEmpty
                ? (annotation.rect.width >= 4 && annotation.rect.height >= 4)
                : annotation.points.count >= 2
        case .arrow:
            guard annotation.points.count >= 2 else { return false }
            return hypot(
                annotation.points[1].x - annotation.points[0].x,
                annotation.points[1].y - annotation.points[0].y) >= 4
        default:
            return annotation.rect.width >= 2 && annotation.rect.height >= 2
        }
    }

    private func makeDraft(from start: CGPoint, to end: CGPoint) -> Annotation {
        let rect = CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch state.currentTool {
        case .arrow:
            return Annotation(
                kind: .arrow,
                rect: rect,
                points: [start, end],
                color: state.currentColor,
                lineWidth: preferences.lineWidth,
                arrowStyle: preferences.arrowStyle)
        case .mosaic:
            return Annotation(
                kind: .mosaic,
                rect: rect,
                points: [],
                color: state.currentColor,
                mosaicStrength: preferences.mosaicStrength,
                mosaicStyle: preferences.mosaicStyle)
        case .rectangle, .ellipse:
            let kind: AnnotationKind
            switch preferences.shapeKind {
            case .rectangle: kind = .rectangle
            case .roundedRectangle: kind = .roundedRectangle
            case .spotlight: kind = .spotlight
            }
            return Annotation(
                kind: kind,
                rect: rect,
                color: state.currentColor,
                lineWidth: preferences.lineWidth,
                spotlightDimAlpha: preferences.spotlightDimAlpha)
        default:
            return Annotation(
                kind: .rectangle,
                rect: rect,
                color: state.currentColor,
                lineWidth: preferences.lineWidth)
        }
    }

    private func makeStrokeDraft(points: [CGPoint]) -> Annotation {
        let isMosaic = state.currentTool == .mosaic
        return Annotation(
            kind: isMosaic ? .mosaic : .brush,
            points: points,
            color: state.currentColor,
            lineWidth: isMosaic ? 24 : preferences.lineWidth,
            mosaicStrength: preferences.mosaicStrength)
    }

    func updateCursor(at point: CGPoint) {
        switch SelectionGeometry.hitTest(point, in: selection) {
        case .left, .right:
            NSCursor.resizeLeftRight.set()
        case .top, .bottom:
            NSCursor.resizeUpDown.set()
        case .topLeft, .bottomRight, .topRight, .bottomLeft:
            NSCursor.crosshair.set()
        case .inside:
            if state.currentTool == .select {
                NSCursor.openHand.set()
            } else {
                NSCursor.crosshair.set()
            }
        case .outside:
            NSCursor.crosshair.set()
        }
    }

    // MARK: - 键盘

    func handleKey(_ event: NSEvent) -> Bool {
        if textField != nil { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.command) {
            if event.charactersIgnoringModifiers?.lowercased() == "z" {
                if modifiers.contains(.shift) {
                    performRedo()
                } else {
                    performUndo()
                }
                return true
            }
            return false
        }
        switch event.keyCode {
        case 53: // Esc 分级
            let hasSelectionOrTool = state.selectedID != nil
                || state.currentTool != .select
            switch EditorKeyboard.escapeAction(
                isEditingText: false, hasSelectionOrTool: hasSelectionOrTool) {
            case .cancelTextEditing:
                cancelTextEditing()
            case .clearSelection:
                state.selectedID = nil
                state.currentTool = .select
                refreshToolbar(animated: false)
            case .cancelCapture:
                cancel()
            }
            return true
        case 36, 76: // Enter 完成（贴图编辑回贴，截图编辑复制）
            if lockSelection { finishPin() } else { finishCopy() }
            return true
        case 51, 117: // Delete 删除选中标注
            if state.deleteSelected() {
                refreshToolbar(animated: false)
            }
            return true
        default:
            break
        }
        if !modifiers.contains(.option),
           let character = event.charactersIgnoringModifiers?.first,
           let tool = EditorKeyboard.tool(forKey: character) {
            state.currentTool = tool
            if tool == .rectangle, preferences.shapeKind == .spotlight {
                preferences.shapeKind = .rectangle
                onPreferencesChange(preferences)
            } else if tool == .ellipse {
                preferences.shapeKind = .spotlight
                onPreferencesChange(preferences)
            }
            refreshToolbar(animated: false)
            return true
        }
        return false
    }

    private func performUndo() {
        state.undo()
        refreshToolbar(animated: false)
    }

    private func performRedo() {
        state.redo()
        refreshToolbar(animated: false)
    }

    // MARK: - 完成动作

    private func finishCopy() {
        if textField != nil { commitTextEditing() }
        let selection = self.selection
        let onCopy = self.onCopy
        closeAndExportPNGAsync { data in
            guard let data else { return }
            onCopy(data, selection)
        }
    }

    private func finishPin() {
        if textField != nil { commitTextEditing() }
        let selection = self.selection
        let onPin = self.onPin
        closeAndExportPNGAsync { data in
            guard let data else { return }
            onPin(data, selection)
        }
    }

    private func finishSave() {
        if textField != nil { commitTextEditing() }
        let onSave = self.onSave
        // 先关闭编辑器释放全屏 screenSaver 窗口与冻结帧，下一拍错峰合成编码后再弹保存面板。
        closeAndExportPNGAsync { data in
            guard let data else { return }
            onSave(data)
        }
    }

    /// 供内置压测模式触发真实错峰关闭+导出管线（不弹系统保存框、不写用户剪切板）。
    func completeSaveForStressTest() async -> Data? {
        await withCheckedContinuation { continuation in
            closeAndExportPNGAsync { data in
                continuation.resume(returning: data)
            }
        }
    }

    /// 先同步关闭编辑器并 flush 释放全屏窗口与 GPU 纹理，下一拍 RunLoop 错峰合成位图，
    /// 再将 PNG 编码移至后台线程，彻底避免全屏编辑表面与导出/编码峰值叠加。
    private func closeAndExportPNGAsync(completion: @escaping @MainActor (Data?) -> Void) {
        let frozen = frozenCGImage
        let frame = baseFrame
        let rect = selection
        let scale = exportScale
        let annotations = state.annotations
        let exportCache = NSCache<NSUUID, NSImage>()
        exportCache.countLimit = 24
        exportCache.totalCostLimit = 24 * 1024 * 1024
        for item in annotations where item.kind == .mosaic {
            let key = item.id as NSUUID
            if let existing = mosaicCache.object(forKey: key) {
                exportCache.setObject(existing, forKey: key, cost: Self.estimatedImageCost(existing, scale: scale))
            }
        }
        close()
        DispatchQueue.main.async {
            let composite = EditorExport.renderCompositeImage(
                frozen: frozen,
                screenFrame: frame,
                selection: rect,
                scale: scale,
                annotations: annotations,
                mosaicImage: { annotation in
                    let key = annotation.id as NSUUID
                    if let cached = exportCache.object(forKey: key) {
                        return cached
                    }
                    let image = EditorExport.makeMosaicImage(
                        frozen: frozen, annotation: annotation,
                        screenFrame: frame, scale: scale)
                    if let image {
                        exportCache.setObject(image, forKey: key, cost: Self.estimatedImageCost(image, scale: scale))
                    }
                    return image
                })
            exportCache.removeAllObjects()
            guard let composite else {
                Self.scheduleMemoryRelief()
                completion(nil)
                return
            }
            Task.detached(priority: .userInitiated) {
                let data = EditorExport.encodePNG(composite)
                await MainActor.run {
                    Self.scheduleMemoryRelief()
                    completion(data)
                }
            }
        }
    }

    /// 下一轮事件循环主动催促系统分配器归还已释放的空闲内存页。
    private static func scheduleMemoryRelief() {
        DispatchQueue.main.async { malloc_zone_pressure_relief(nil, 0) }
    }

    /// 马赛克像素化图（受 countLimit + totalCostLimit 约束的缓存；拖拽草稿不缓存）。
    func mosaicImage(for annotation: Annotation) -> NSImage? {
        if draft?.id == annotation.id { return nil }
        let key = annotation.id as NSUUID
        if let cached = mosaicCache.object(forKey: key) { return cached }
        guard let image = EditorExport.makeMosaicImage(
            frozen: frozenCGImage, annotation: annotation,
            screenFrame: baseFrame, scale: exportScale) else { return nil }
        mosaicCache.setObject(image, forKey: key, cost: Self.estimatedImageCost(image, scale: exportScale))
        return image
    }

    private static func estimatedImageCost(_ image: NSImage, scale: CGFloat) -> Int {
        max(1, Int((image.size.width * scale).rounded()))
            * max(1, Int((image.size.height * scale).rounded())) * 4
    }
}
