// 开机自启动服务封装，基于 ServiceManagement（SMAppService.mainApp）注册并校验主应用登录项状态。
import ServiceManagement

enum LoginStartup {
    /// 启用开机自启动；若尚未注册则发起注册，并将待系统批准或安装异常映射为本地化错误。
    static func enable() throws {
        let service = SMAppService.mainApp
        if service.status == .notRegistered { try service.register() }
        switch service.status {
        case .enabled: return
        case .requiresApproval:
            throw LayoutError.invalid("开机自启动需要在系统设置的“通用 → 登录项”中允许 Back2Launch。")
        case .notFound:
            throw LayoutError.invalid("未找到 Back2Launch 登录项，请确认应用已完整安装。")
        case .notRegistered:
            throw LayoutError.invalid("Back2Launch 开机自启动注册未生效。")
        @unknown default:
            throw LayoutError.invalid("无法识别 Back2Launch 登录项状态。")
        }
    }
}
