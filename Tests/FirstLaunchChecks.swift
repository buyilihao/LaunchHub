import AppKit
import Carbon

@main struct FirstLaunchChecks {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let url = root.appendingPathComponent("fresh/layout.json")
        let store = Store(stateURL: url)
        let layout = try store.layout.validated()
        precondition(!layout.scrolling && layout.columns == 7 && layout.rows == 5)
        precondition(layout.iconSize == 116 && layout.background == "wallpaper" && layout.dimming == 0.30)
        precondition(!layout.hideNames && layout.hideDock && layout.showMenuBarIcon && !layout.showDockIcon && layout.iconStyle == .classic)
        precondition(layout.hidden == ["/System/Applications/Apps.app"], "全新安装默认隐藏系统 Apps 应用")
        precondition(layout.version == 4, "当前布局格式为 v4")
        precondition(layout.shortcut == "f4" && layout.resolvedShortcut == KeyShortcut(keyCode: 118, modifiers: 0, label: "F4"))
        precondition(layout.hotCorner == "off" && layout.screen == "cursor" && layout.pageReturnPolicy == .always)
        precondition(!layout.showHiddenInSearch && layout.optionUninstall)
        precondition(layout.customShortcut == nil && layout.sources.isEmpty && layout.disabledSources.isEmpty)
        func launchEvent(id: AEEventID, propData: OSType?) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: id,
                targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let propData {
                event.setParam(NSAppleEventDescriptor(enumCode: propData), forKeyword: AEKeyword(keyAEPropData))
            }
            return event
        }
        let loginItemFlag = OSType(keyAELaunchedAsLogInItem)
        precondition(LoginLaunch.isBackgroundLaunch(event: launchEvent(id: AEEventID(kAEOpenApplication), propData: loginItemFlag)),
                     "登录项自动启动事件应识别为后台启动")
        precondition(!LoginLaunch.isBackgroundLaunch(event: launchEvent(id: AEEventID(kAEOpenApplication), propData: nil)),
                     "手动打开缺少登录项标记不能后台启动")
        precondition(!LoginLaunch.isBackgroundLaunch(event: launchEvent(id: AEEventID(kAEOpenApplication), propData: OSType(keyAELaunchedAsServiceItem))),
                     "其他启动属性不能误判为登录项启动")
        precondition(!LoginLaunch.isBackgroundLaunch(event: launchEvent(id: AEEventID(kAEReopenApplication), propData: loginItemFlag)),
                     "仅打开应用事件才可能是登录项启动")
        precondition(!LoginLaunch.isBackgroundLaunch(event: nil), "无打开事件时按正常启动显示")
        var registrations = 0
        try store.initializeFirstLaunch {
            precondition(FileManager.default.fileExists(atPath: url.path), "保存配置后才能注册登录项")
            registrations += 1
        }
        try store.initializeFirstLaunch { registrations += 1 }
        precondition(registrations == 1)
        let reopened = Store(stateURL: url)
        try reopened.initializeFirstLaunch { registrations += 1 }
        precondition(reopened.layout == layout && registrations == 1, "重启不重复开启登录项")

        var existing = layout
        existing.shortcut = "optionSpace"; existing.hotCorner = "bl"; existing.showDockIcon = true
        existing.iconSize = 100; existing.dimming = 0.25; existing.hidden = []
        try JSONEncoder().encode(existing).write(to: url)
        let upgraded = Store(stateURL: url)
        try upgraded.initializeFirstLaunch { registrations += 1 }
        precondition(upgraded.layout == existing && registrations == 1, "升级保留用户设置及登录项选择")

        let invalidURL = root.appendingPathComponent("invalid.json")
        try Data("invalid".utf8).write(to: invalidURL)
        let invalid = Store(stateURL: invalidURL)
        try invalid.initializeFirstLaunch { registrations += 1 }
        precondition(invalid.error != nil && registrations == 1, "读取失败不是全新安装")
        let invalidContents = try Data(contentsOf: invalidURL)
        precondition(invalidContents == Data("invalid".utf8))

        let failedURL = root.appendingPathComponent("registration-failure.json")
        let failed = Store(stateURL: failedURL)
        enum Failure: Error { case registration }
        do {
            try failed.initializeFirstLaunch { throw Failure.registration }
            fatalError("注册错误必须向调用者报告")
        } catch Failure.registration {}
        try Store(stateURL: failedURL).initializeFirstLaunch { registrations += 1 }
        precondition(registrations == 1, "注册失败后不在每次启动时重复改变系统登录项")

        let blocked = root.appendingPathComponent("blocked")
        try Data("occupied".utf8).write(to: blocked)
        let unwritable = Store(stateURL: blocked.appendingPathComponent("layout.json"))
        do {
            try unwritable.initializeFirstLaunch { registrations += 1 }
            fatalError("配置写入失败必须向调用者报告")
        } catch is CocoaError {}
        precondition(registrations == 1, "无法保存默认配置时不能更改系统登录项")
        print("PASS: fresh defaults, login launch detection, first-launch registration, restart/upgrade preservation, corrupt configuration and setup failures")
    }
}
