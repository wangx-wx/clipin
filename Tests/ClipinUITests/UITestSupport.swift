import AppKit
import Foundation

@MainActor
enum UITestSupport {
    private static var initialized = false

    static func ensureAppReady() {
        guard !initialized else { return }
        initialized = true
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
    }

    static func allSubviews(in root: NSView) -> [NSView] {
        var result: [NSView] = []
        func visit(_ view: NSView) {
            result.append(view)
            for child in view.subviews {
                visit(child)
            }
        }
        visit(root)
        return result
    }

    static func allLabelTexts(in root: NSView) -> [String] {
        allSubviews(in: root)
            .compactMap { $0 as? NSTextField }
            .filter { !$0.isHidden }
            .map(\.stringValue)
    }

    static func findControl(in root: NSView, accessibilityLabel: String) -> NSControl? {
        allSubviews(in: root)
            .compactMap { $0 as? NSControl }
            .first { $0.accessibilityLabel() == accessibilityLabel }
    }

    static func findButton(in root: NSView, title: String) -> NSButton? {
        allSubviews(in: root)
            .compactMap { $0 as? NSButton }
            .first { $0.title == title || $0.accessibilityLabel() == title }
    }

    static func rectInRoot(_ view: NSView, root: NSView) -> CGRect {
        view.convert(view.bounds, to: root)
    }

    static func isWithinBounds(_ inner: CGRect, outer: CGRect, tolerance: CGFloat = 1.0) -> Bool {
        inner.width > 0
            && inner.height > 0
            && inner.minX >= outer.minX - tolerance
            && inner.minY >= outer.minY - tolerance
            && inner.maxX <= outer.maxX + tolerance
            && inner.maxY <= outer.maxY + tolerance
    }

    static func makeKeyDownEvent(
        keyCode: UInt16,
        characters: String = "",
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode)
    }

    static func makeTempDirectory(prefix: String = "clipin-ui-test") -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
