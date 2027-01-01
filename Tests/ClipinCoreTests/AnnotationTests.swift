import CoreGraphics
import Foundation
import Testing
import ClipinCore

@Suite("Annotation")
struct AnnotationTests {
    let red = AnnotationColor(red: 1, green: 0.23, blue: 0.19)

    private func rectAnnotation(x: CGFloat = 100) -> Annotation {
        Annotation(kind: .rectangle,
                   rect: CGRect(x: x, y: 100, width: 200, height: 100),
                   color: red, lineWidth: 3)
    }

    @Test("编号数字颜色按底色明暗自动黑白")
    func badgeTextColorFollowsLuminance() {
        #expect(AnnotationColor(red: 1, green: 1, blue: 1).badgeTextIsBlack)
        #expect(AnnotationColor(red: 1, green: 0.84, blue: 0).badgeTextIsBlack)
        #expect(!AnnotationColor(red: 0, green: 0, blue: 0).badgeTextIsBlack)
        #expect(!AnnotationColor(red: 0, green: 0.48, blue: 1).badgeTextIsBlack)
    }

    @Test("全部工具共用当前颜色，切换工具不换色")
    func sharedCurrentColorAcrossTools() {
        var state = EditorState()
        state.currentColor = red
        state.currentTool = .rectangle
        state.add(rectAnnotation())
        state.currentTool = .arrow
        #expect(state.currentColor == red)
        state.currentTool = .text
        #expect(state.currentColor == red)
    }

    @Test("新增标注选中新标注，撤销/重做往返")
    func addUndoRedo() {
        var state = EditorState()
        let a = rectAnnotation()
        state.add(a)
        #expect(state.annotations.count == 1)
        #expect(state.selectedID == a.id)
        #expect(state.canUndo)
        state.undo()
        #expect(state.annotations.isEmpty)
        #expect(state.selectedID == nil)
        #expect(state.canRedo)
        state.redo()
        #expect(state.annotations == [a])
    }

    @Test("新操作清空重做栈")
    func newEditClearsRedo() {
        var state = EditorState()
        state.add(rectAnnotation())
        state.undo()
        state.add(rectAnnotation(x: 300))
        #expect(!state.canRedo)
    }

    @Test("移动标注可撤销，马赛克不可移动")
    func moveAndMosaicImmovable() {
        var state = EditorState()
        let a = rectAnnotation()
        state.add(a)
        let movedRect = state.move(id: a.id, by: CGSize(width: 10, height: -5))
        #expect(movedRect)
        #expect(state.annotations[0].rect.origin == CGPoint(x: 110, y: 95))
        state.undo()
        #expect(state.annotations[0].rect.origin == CGPoint(x: 100, y: 100))

        let mosaic = Annotation(kind: .mosaic,
                                points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 50)],
                                color: red, lineWidth: 24, mosaicStrength: 12)
        state.add(mosaic)
        let movedMosaic = state.move(id: mosaic.id, by: CGSize(width: 10, height: 10))
        #expect(!movedMosaic)
        #expect(state.annotations.last?.points.first == CGPoint(x: 0, y: 0))
    }

    @Test("画笔整笔移动")
    func brushMovesAsWhole() {
        var state = EditorState()
        let brush = Annotation(kind: .brush,
                               points: [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 20)],
                               color: red, lineWidth: 3)
        state.add(brush)
        let movedBrush = state.move(id: brush.id, by: CGSize(width: 5, height: 5))
        #expect(movedBrush)
        #expect(state.annotations[0].points == [CGPoint(x: 5, y: 5), CGPoint(x: 15, y: 25)])
    }

    @Test("Delete 删除选中单个标注且可撤销")
    func deleteSelected() {
        var state = EditorState()
        let a = rectAnnotation()
        state.add(a)
        state.add(rectAnnotation(x: 400))
        state.selectedID = a.id
        let deleted = state.deleteSelected()
        #expect(deleted)
        #expect(state.annotations.count == 1)
        #expect(state.selectedID == nil)
        state.undo()
        #expect(state.annotations.count == 2)
        state.selectedID = nil
        let deletedAgain = state.deleteSelected()
        #expect(!deletedAgain)
    }

    @Test("编号自动递增，移动不改序，删除不回退计数")
    func badgeNumbering() {
        var state = EditorState()
        let first = state.makeBadge(at: CGPoint(x: 10, y: 10))
        let second = state.makeBadge(at: CGPoint(x: 50, y: 10))
        state.add(first)
        state.add(second)
        #expect(first.number == 1)
        #expect(second.number == 2)
        let movedBadge = state.move(id: first.id, by: CGSize(width: 100, height: 0))
        #expect(movedBadge)
        #expect(state.annotations[0].number == 1)
        state.selectedID = second.id
        state.deleteSelected()
        let third = state.makeBadge(at: .zero)
        #expect(third.number == 3)
    }

    @Test("文字重编辑更新内容且可撤销，空文字删除")
    func textReedit() {
        var state = EditorState()
        let text = Annotation(kind: .text,
                              rect: CGRect(x: 10, y: 10, width: 80, height: 24),
                              text: "旧", color: red, fontSize: 18)
        state.add(text)
        let updated = state.updateText(
            id: text.id, text: "新",
            rect: CGRect(x: 10, y: 10, width: 40, height: 24))
        #expect(updated)
        #expect(state.annotations[0].text == "新")
        state.undo()
        #expect(state.annotations[0].text == "旧")
        let cleared = state.updateText(id: text.id, text: "  ", rect: text.rect)
        #expect(cleared)
        #expect(state.annotations.isEmpty)
    }

    @Test("Undo 历史栈受 maxHistoryCount 上限约束，丢弃最旧快照防止无限增长")
    func undoStackRespectsMaxHistoryCount() {
        #expect(EditorState().maxHistoryCount == 50)
        var state = EditorState(maxHistoryCount: 5)
        for _ in 0..<12 {
            state.add(rectAnnotation())
        }
        #expect(state.annotations.count == 12)
        var undoSteps = 0
        while state.canUndo {
            state.undo()
            undoSteps += 1
        }
        #expect(undoSteps == 5)
        #expect(state.annotations.count == 7)
    }

    @Test("命中测试：矩形边框、内部空白不命中、顶层优先")
    func hitTestingShapes() {
        var state = EditorState()
        let a = rectAnnotation()
        state.add(a)
        // 边框上命中，内部空白不命中（描边工具）。
        #expect(state.hitTest(CGPoint(x: 100, y: 150))?.id == a.id)
        #expect(state.hitTest(CGPoint(x: 200, y: 150)) == nil)
        // 容差内命中。
        #expect(state.hitTest(CGPoint(x: 104, y: 150))?.id == a.id)

        let top = rectAnnotation()
        state.add(top)
        #expect(state.hitTest(CGPoint(x: 100, y: 150))?.id == top.id)
    }

    @Test("命中测试：箭头线段、画笔点列、文字框、编号圆")
    func hitTestingOtherKinds() {
        var state = EditorState()
        let arrow = Annotation(kind: .arrow,
                               rect: CGRect(x: 0, y: 0, width: 100, height: 100),
                               color: red, lineWidth: 3)
        let brush = Annotation(kind: .brush,
                               points: [CGPoint(x: 200, y: 0), CGPoint(x: 300, y: 0)],
                               color: red, lineWidth: 3)
        let text = Annotation(kind: .text,
                              rect: CGRect(x: 0, y: 200, width: 80, height: 24),
                              text: "hi", color: red, fontSize: 18)
        let badge = Annotation(kind: .badge,
                               rect: CGRect(x: 200, y: 200, width: 28, height: 28),
                               number: 1, color: red, badgeSize: 28)
        for item in [arrow, brush, text, badge] { state.add(item) }
        #expect(state.hitTest(CGPoint(x: 50, y: 50))?.id == arrow.id)
        #expect(state.hitTest(CGPoint(x: 250, y: 2))?.id == brush.id)
        #expect(state.hitTest(CGPoint(x: 40, y: 212))?.id == text.id)
        #expect(state.hitTest(CGPoint(x: 214, y: 214))?.id == badge.id)
        #expect(state.hitTest(CGPoint(x: 600, y: 600)) == nil)
    }

    @Test("标注 bounds：画笔/马赛克按点列加半径")
    func boundsForStrokes() {
        let brush = Annotation(kind: .brush,
                               points: [CGPoint(x: 10, y: 10), CGPoint(x: 30, y: 50)],
                               color: red, lineWidth: 4)
        #expect(brush.bounds == CGRect(x: 8, y: 8, width: 24, height: 44))
    }

    @Test("编辑参数默认值与旧存档解码兼容")
    func editorPreferencesDefaultsAndLegacyDecode() throws {
        let prefs = EditorPreferences()
        #expect(prefs.lineWidth > 0)
        #expect(prefs.fontSize > 0)
        #expect(prefs.badgeSize > 0)
        #expect(prefs.mosaicStrength > 0)
        // 旧版 Settings 存档没有 editor 字段，解码回落默认。
        let legacy = Data(#"{"historyLimit": 100}"#.utf8)
        let decoded = try JSONDecoder().decode(Settings.self, from: legacy)
        #expect(decoded.historyLimit == 100)
        #expect(decoded.editor == EditorPreferences())
        // 往返保留。
        var settings = Settings()
        settings.editor.lineWidth = 6
        settings.editor.color = red
        settings.editor.shapeKind = .roundedRectangle
        settings.editor.arrowStyle = .filled
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(Settings.self, from: data) == settings)
    }

    @Test("圆角矩形命中测试与移动，箭头样式默认锥形实心")
    func roundedRectangleAndArrowStyles() throws {
        var state = EditorState()
        let rounded = Annotation(
            kind: .roundedRectangle,
            rect: CGRect(x: 100, y: 100, width: 200, height: 100),
            color: red, lineWidth: 3)
        state.add(rounded)
        #expect(state.hitTest(CGPoint(x: 100, y: 150))?.id == rounded.id)
        #expect(state.hitTest(CGPoint(x: 200, y: 150)) == nil)
        let movedRounded = state.move(id: rounded.id, by: CGSize(width: 20, height: 10))
        #expect(movedRounded)
        #expect(state.annotations[0].rect.origin == CGPoint(x: 120, y: 110))

        let arrow = Annotation(kind: .arrow, points: [.zero, CGPoint(x: 50, y: 50)])
        #expect(arrow.arrowStyle == .tapered)
        #expect(ArrowStyle.allCases == [.tapered, .filled, .line, .straight, .wavy])
        #expect(ShapeKind.allCases == [.rectangle, .roundedRectangle, .spotlight])
        #expect(MosaicStyle.allCases == [.pixel, .blur, .solid])
        #expect(EditorPreferences().shapeKind == .rectangle)
        #expect(EditorPreferences().arrowStyle == .tapered)
        #expect(EditorPreferences().mosaicStyle == .pixel)
        #expect(EditorPreferences().spotlightDimAlpha > 0)

        // 聚光灯标注支持命中测试与移动。
        let spotlight = Annotation(
            kind: .spotlight,
            rect: CGRect(x: 40, y: 40, width: 160, height: 60),
            spotlightDimAlpha: 0.55)
        state.add(spotlight)
        #expect(state.hitTest(CGPoint(x: 100, y: 70))?.id == spotlight.id)
        let movedSpot = state.move(id: spotlight.id, by: CGSize(width: 10, height: 10))
        #expect(movedSpot)
        #expect(state.annotations.last?.rect.origin == CGPoint(x: 50, y: 50))

        // 矩形马赛克（无 points 时以 rect 为 bounds）且不可移动。
        let rectMosaic = Annotation(
            kind: .mosaic,
            rect: CGRect(x: 10, y: 10, width: 100, height: 40),
            mosaicStyle: .blur)
        #expect(rectMosaic.bounds == CGRect(x: 10, y: 10, width: 100, height: 40))
        #expect(rectMosaic.hitTest(CGPoint(x: 50, y: 30)))
        #expect(!rectMosaic.canMove)

        // 旧版 EditorPreferences 存档不含新字段时回落默认值。
        let legacyEditor = Data(#"{"lineWidth": 5}"#.utf8)
        let decoded = try JSONDecoder().decode(EditorPreferences.self, from: legacyEditor)
        #expect(decoded.lineWidth == 5)
        #expect(decoded.shapeKind == .rectangle)
        #expect(decoded.arrowStyle == .tapered)
        #expect(decoded.mosaicStyle == .pixel)
    }
}

@Suite("ToolbarPlacement")
struct ToolbarPlacementTests {
    let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let toolbar = CGSize(width: 560, height: 84)

    @Test("优先选区上方 8pt，水平居中对齐")
    func prefersAbove() {
        let selection = CGRect(x: 400, y: 300, width: 400, height: 300)
        let result = ToolbarPlacement.frame(
            selection: selection, toolbarSize: toolbar, in: bounds)
        #expect(result.placement == .above)
        #expect(result.frame.minY == selection.maxY + 8)
        #expect(result.frame.midX == selection.midX)
    }

    @Test("上方不足放下方")
    func fallsBelow() {
        let selection = CGRect(x: 400, y: 600, width: 400, height: 280)
        let result = ToolbarPlacement.frame(
            selection: selection, toolbarSize: toolbar, in: bounds)
        #expect(result.placement == .below)
        #expect(result.frame.maxY == selection.minY - 8)
    }

    @Test("上下不足放右侧，再不足放左侧")
    func fallsRightThenLeft() {
        let leftish = CGRect(x: 100, y: 60, width: 400, height: 760)
        let right = ToolbarPlacement.frame(
            selection: leftish, toolbarSize: toolbar, in: bounds)
        #expect(right.placement == .right)
        #expect(right.frame.minX == leftish.maxX + 8)

        let rightish = CGRect(x: 940, y: 60, width: 400, height: 760)
        let left = ToolbarPlacement.frame(
            selection: rightish, toolbarSize: toolbar, in: bounds)
        #expect(left.placement == .left)
        #expect(left.frame.maxX == rightish.minX - 8)
    }

    @Test("四边放不下浮选区内侧底部且不超屏")
    func insideBottomWhenNearFullScreen() {
        let selection = CGRect(x: 20, y: 20, width: 1400, height: 860)
        let result = ToolbarPlacement.frame(
            selection: selection, toolbarSize: toolbar, in: bounds)
        #expect(result.placement == .insideBottom)
        #expect(bounds.contains(result.frame))
        #expect(result.frame.minY >= selection.minY)
    }

    @Test("小选区工具栏可宽于选区，中心对齐后钳制在屏内")
    func smallSelectionClamped() {
        let selection = CGRect(x: 10, y: 400, width: 60, height: 40)
        let result = ToolbarPlacement.frame(
            selection: selection, toolbarSize: toolbar, in: bounds)
        #expect(result.placement == .above)
        #expect(result.frame.minX >= bounds.minX)
        #expect(result.frame.maxX <= bounds.maxX)
    }

    @Test("工具栏在上方时尺寸标签改选区内侧左上角")
    func labelInsideWhenToolbarAbove() {
        let selection = CGRect(x: 400, y: 300, width: 400, height: 300)
        let label = CGSize(width: 90, height: 22)
        let frame = ToolbarPlacement.labelFrame(
            selection: selection, labelSize: label,
            placement: .above, in: bounds)
        #expect(frame.minX == selection.minX + 8)
        #expect(frame.maxY == selection.maxY - 8)
        // 工具栏不在上方时标签回选区上方。
        let above = ToolbarPlacement.labelFrame(
            selection: selection, labelSize: label,
            placement: .below, in: bounds)
        #expect(above.minY == selection.maxY + 8)
    }
}

@Suite("EditorKeyboard")
struct EditorKeyboardTests {
    @Test("工具快捷键映射 V/R/O/A/P/T/N/M")
    func toolShortcuts() {
        #expect(EditorKeyboard.tool(forKey: "v") == .select)
        #expect(EditorKeyboard.tool(forKey: "R") == .rectangle)
        #expect(EditorKeyboard.tool(forKey: "o") == .ellipse)
        #expect(EditorKeyboard.tool(forKey: "a") == .arrow)
        #expect(EditorKeyboard.tool(forKey: "p") == .brush)
        #expect(EditorKeyboard.tool(forKey: "t") == .text)
        #expect(EditorKeyboard.tool(forKey: "n") == .badge)
        #expect(EditorKeyboard.tool(forKey: "m") == .mosaic)
        #expect(EditorKeyboard.tool(forKey: "x") == nil)
    }

    @Test("Esc 行为：文字编辑取消文字，其余直接退出")
    func escapeTiers() {
        #expect(EditorKeyboard.escapeAction(
            isEditingText: true, hasSelectionOrTool: true) == .cancelTextEditing)
        #expect(EditorKeyboard.escapeAction(
            isEditingText: false, hasSelectionOrTool: true) == .cancelCapture)
        #expect(EditorKeyboard.escapeAction(
            isEditingText: false, hasSelectionOrTool: false) == .cancelCapture)
    }
}

@Suite("AnnotationRenderPlan")
struct AnnotationRenderPlanTests {
    private let red = AnnotationColor(red: 1, green: 0, blue: 0, alpha: 1)

    @Test("渲染分层：马赛克在底、聚光灯统一在中、矢量标注在顶且保持各自顺序")
    func separatesLayersInSchemeBOrder() {
        let rect1 = Annotation(
            kind: .rectangle, rect: CGRect(x: 10, y: 10, width: 50, height: 50), color: red)
        let mosaic1 = Annotation(
            kind: .mosaic, rect: CGRect(x: 20, y: 20, width: 60, height: 40), color: red)
        let spot1 = Annotation(
            kind: .spotlight, rect: CGRect(x: 100, y: 100, width: 80, height: 60),
            color: red, spotlightDimAlpha: 0.45)
        let mosaic2 = Annotation(
            kind: .mosaic, rect: CGRect(x: 30, y: 30, width: 40, height: 40), color: red)
        let arrow = Annotation(
            kind: .arrow, points: [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 40)], color: red)
        let spot2 = Annotation(
            kind: .spotlight, rect: CGRect(x: 140, y: 120, width: 90, height: 70),
            color: red, spotlightDimAlpha: 0.7)

        let plan = AnnotationRenderPlan.build(
            annotations: [rect1, mosaic1, spot1, mosaic2, arrow, spot2])

        #expect(plan.mosaics.map(\.id) == [mosaic1.id, mosaic2.id])
        #expect(plan.spotlights.map(\.id) == [spot1.id, spot2.id])
        #expect(plan.foregrounds.map(\.id) == [rect1.id, arrow.id])
        #expect(plan.spotlightDimAlpha == 0.7)
    }

    @Test("拖拽中的聚光灯草稿也并入统一聚光灯层并决定最新压暗强度")
    func includesDraftSpotlightInUnifiedLayer() {
        let spot1 = Annotation(
            kind: .spotlight, rect: CGRect(x: 10, y: 10, width: 60, height: 60),
            color: red, spotlightDimAlpha: 0.5)
        let draftSpot = Annotation(
            kind: .spotlight, rect: CGRect(x: 100, y: 100, width: 80, height: 80),
            color: red, spotlightDimAlpha: 0.65)

        let plan = AnnotationRenderPlan.build(annotations: [spot1], draft: draftSpot)

        #expect(plan.spotlights.map(\.id) == [spot1.id, draftSpot.id])
        #expect(plan.spotlightDimAlpha == 0.65)
    }

    @Test("无聚光灯时 spotlightDimAlpha 为 nil")
    func noSpotlightsHasNilDimAlpha() {
        let text = Annotation(
            kind: .text, rect: CGRect(x: 10, y: 10, width: 40, height: 20),
            text: "hi", color: red)
        let plan = AnnotationRenderPlan.build(annotations: [text])
        #expect(plan.spotlights.isEmpty)
        #expect(plan.spotlightDimAlpha == nil)
        #expect(!plan.spotlightsOverlap)
        #expect(plan.foregrounds.map(\.id) == [text.id])
    }

    @Test("聚光灯重叠判定：单个或互不重叠返回 false，相交时返回 true")
    func detectsSpotlightOverlap() {
        let spotA = Annotation(
            kind: .spotlight, rect: CGRect(x: 10, y: 10, width: 80, height: 60),
            color: red, spotlightDimAlpha: 0.55)
        let spotB = Annotation(
            kind: .spotlight, rect: CGRect(x: 120, y: 10, width: 80, height: 60),
            color: red, spotlightDimAlpha: 0.55)
        let spotC = Annotation(
            kind: .spotlight, rect: CGRect(x: 60, y: 40, width: 80, height: 60),
            color: red, spotlightDimAlpha: 0.55)

        #expect(!AnnotationRenderPlan.build(annotations: [spotA]).spotlightsOverlap)
        #expect(!AnnotationRenderPlan.build(annotations: [spotA, spotB]).spotlightsOverlap)
        #expect(AnnotationRenderPlan.build(annotations: [spotA, spotC]).spotlightsOverlap)
        #expect(AnnotationRenderPlan.build(annotations: [spotA], draft: spotC).spotlightsOverlap)
    }

    @Test("纯矢量与聚光灯不需要位图覆盖层；马赛克/文字/编号仅按最小联合包围盒分配位图")
    func bitmapOverlayBoundsOnlyForRasterAnnotations() {
        let selection = CGRect(x: 100, y: 100, width: 1000, height: 800)
        let brush = Annotation(
            kind: .brush,
            points: [CGPoint(x: 120, y: 120), CGPoint(x: 400, y: 300)],
            color: red, lineWidth: 4)
        let arrow = Annotation(
            kind: .arrow,
            points: [CGPoint(x: 200, y: 200), CGPoint(x: 500, y: 400)],
            color: red, lineWidth: 3)
        let spot = Annotation(
            kind: .spotlight,
            rect: CGRect(x: 150, y: 150, width: 300, height: 200),
            color: red, spotlightDimAlpha: 0.55)

        let vectorOnly = AnnotationRenderPlan.build(annotations: [brush, arrow, spot])
        #expect(vectorOnly.vectorForegrounds.count == 2)
        #expect(vectorOnly.rasterAnnotations.isEmpty)
        #expect(vectorOnly.rasterBounds(clippedTo: selection) == nil)

        let text = Annotation(
            kind: .text,
            rect: CGRect(x: 200, y: 200, width: 80, height: 24),
            text: "hello", color: red)
        let badge = Annotation(
            kind: .badge,
            rect: CGRect(x: 320, y: 240, width: 28, height: 28),
            number: 1, color: red, badgeSize: 28)

        let mixed = AnnotationRenderPlan.build(annotations: [brush, spot, text, badge])
        #expect(mixed.rasterAnnotations.count == 2)
        let bounds = mixed.rasterBounds(clippedTo: selection)
        #expect(bounds != nil)
        if let bounds {
            // 仅覆盖 text + badge 附近，远小于 1000×800 整张选区
            #expect(bounds.width < 220)
            #expect(bounds.height < 140)
            #expect(selection.contains(bounds))
        }
    }
}
