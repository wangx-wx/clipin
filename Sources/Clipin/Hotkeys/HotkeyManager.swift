import Carbon
import ClipinCore
import Foundation

/// Carbon 全局热键注册与分发。热键事件在主运行循环上投递，
/// 因此回调里可以安全地 assumeIsolated 回到主 actor。
@MainActor
final class HotkeyManager {
    typealias Handler = @MainActor (AppAction) -> Void

    private let handler: Handler
    private var hotKeyRefs: [AppAction: EventHotKeyRef] = [:]
    private var actionsByID: [UInt32: AppAction] = [:]
    private var eventHandlerRef: EventHandlerRef?

    /// EventHotKeyID 签名 "CLPN"，避免与其他应用的热键 ID 混淆。
    private let signature: OSType = 0x434C_504E

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// 注册全部绑定（先注销旧的）。返回注册失败的动作及 OSStatus，
    /// 常见原因是组合已被其他应用占用。
    @discardableResult
    func register(bindings: HotkeyBindings) -> [AppAction: OSStatus] {
        unregisterAll()
        installEventHandlerIfNeeded()

        var failures: [AppAction: OSStatus] = [:]
        for (index, action) in AppAction.allCases.enumerated() {
            guard let hotkey = bindings[action] else { continue }
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                hotkey.keyCode,
                hotkey.modifiers.carbonFlags,
                EventHotKeyID(signature: signature, id: id),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[action] = ref
                actionsByID[id] = action
            } else {
                failures[action] = status
            }
        }
        return failures
    }

    /// 录制新快捷键期间暂停全部全局热键，避免按到现组合触发动作本身；
    /// 恢复时重新 register(bindings:)。
    func suspend() {
        unregisterAll()
    }

    func shutdown() {
        unregisterAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func unregisterAll() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actionsByID.removeAll()
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            clipinHotKeyEventHandler,
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
    }

    fileprivate func handleHotKey(id: UInt32) {
        guard let action = actionsByID[id] else { return }
        handler(action)
    }
}

/// Carbon C 回调：取出 EventHotKeyID 后转发给 HotkeyManager。
/// userData 是 HotkeyManager 的未保留指针；管理器生命周期覆盖整个应用运行期，
/// shutdown 时先卸载事件处理器，不会悬空。
private func clipinHotKeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    // 热键事件在主运行循环投递。
    MainActor.assumeIsolated {
        manager.handleHotKey(id: hotKeyID.id)
    }
    return noErr
}
