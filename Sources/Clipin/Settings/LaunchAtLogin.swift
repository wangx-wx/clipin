import Foundation
import ServiceManagement

/// 开机启动（SMAppService，macOS 13+，Clipin 目标 14+）。
/// 以系统实际状态为准：开关显示读 status，切换失败如实报错不假装成功。
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// 切换开机启动。成功返回 nil，失败返回给用户看的原因。
    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
