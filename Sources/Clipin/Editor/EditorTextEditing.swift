import AppKit
import ClipinCore

/// 编辑器文字标注输入：点击放置、双击重编辑、Enter 提交、Esc 取消。
extension EditorController {
    // MARK: - 文字编辑

    func beginTextEditing(at point: CGPoint) {
        editingTextID = nil
        editingTextOrigin = point
        showTextField(text: "", at: point)
    }

    func beginTextEditing(existing annotation: Annotation) {
        editingTextID = annotation.id
        editingTextOrigin = annotation.rect.origin
        showTextField(text: annotation.text, at: annotation.rect.origin)
    }

    func showTextField(text: String, at origin: CGPoint) {
        guard let view else { return }
        let field = NSTextField(string: text)
        field.font = NSFont.systemFont(ofSize: preferences.fontSize, weight: .medium)
        field.textColor = state.currentColor.nsColor
        field.isBordered = true
        field.focusRingType = .none
        field.allowsEditingTextAttributes = false
        field.backgroundColor = NSColor.white.withAlphaComponent(0.85)
        field.delegate = self
        let local = CGPoint(
            x: origin.x - screen.frame.minX,
            y: origin.y - screen.frame.minY)
        field.frame = CGRect(
            x: local.x, y: local.y,
            width: 220, height: preferences.fontSize * 1.6)
        view.addSubview(field)
        textField = field
        window?.makeFirstResponder(field)
    }

    func commitTextEditing() {
        guard let field = textField else { return }
        let text = field.stringValue
        let font = NSFont.systemFont(ofSize: preferences.fontSize, weight: .medium)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let rect = CGRect(
            origin: editingTextOrigin,
            size: CGSize(width: max(size.width, 10), height: size.height))
        removeTextField()
        if let editingTextID {
            state.updateText(id: editingTextID, text: text, rect: rect)
        } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state.add(Annotation(
                kind: .text, rect: rect, text: text,
                color: state.currentColor, fontSize: preferences.fontSize))
        }
        editingTextID = nil
        refreshToolbar(animated: false)
    }

    func cancelTextEditing() {
        removeTextField()
        editingTextID = nil
        view?.needsDisplay = true
    }

    func removeTextField() {
        textField?.removeFromSuperview()
        textField = nil
        if let view {
            window?.makeFirstResponder(view)
        }
    }

    func control(
        _ control: NSControl, textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitTextEditing()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTextEditing()
            return true
        }
        return false
    }

}

/// 全屏覆盖/编辑窗口：nonactivatingPanel 在框选阶段不抢前台应用焦点
/// （保持背后窗口激活配色），同时接收鼠标拖拽与 Esc 键。
final class EditorWindow: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    init(screen: NSScreen, contentView: NSView) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        self.contentView = contentView
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        animationBehavior = .none
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}
