// 登录项后台启动判定：依据系统打开应用 Apple Event 的属性区分登录时自动启动与手动打开。
import AppKit
import Carbon

enum LoginLaunch {
    /// 仅当打开应用事件携带 `keyAELaunchedAsLogInItem` 时视为登录时由登录项自动拉起；
    /// 手动打开、Dock/菜单栏唤起与安装包 postinstall 的 `open` 均不携带该属性。
    static func isBackgroundLaunch(event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// 在 `applicationDidFinishLaunching` 期间读取当前 Apple Event，判断本次是否为登录项自动启动。
    @MainActor static var isBackgroundStartup: Bool {
        isBackgroundLaunch(event: NSAppleEventManager.shared().currentAppleEvent)
    }
}
