// Finder 自动化集成：通过 AppleEvent 参数安全传递文件路径以打开 Finder “显示简介”窗口。

import AppKit
import Carbon

enum FinderIntegration {
    /// 必须将路径作为 AppleEvent 参数传入，绝不直接拼接进脚本源码。
    @MainActor static func showInformation(for url: URL) async throws {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { throw LayoutError.invalid("简介目标不存在") }
        // 在发送带超时的 AppleEvent 前先请求授权，使系统确认弹窗不会阻塞主线程或耗尽事件超时。
        let permission = await Task.detached {
            let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
            return AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(kCoreEventClass), AEEventID(kAEGetData), true)
        }.value
        guard permission == noErr else {
            if permission == errAEEventNotPermitted {
                throw LayoutError.invalid("Finder 自动化权限未获允许。请在系统设置 → 隐私与安全性 → 自动化中允许 Back2Launch 控制 Finder，再重试。")
            }
            throw LayoutError.invalid("无法取得 Finder 自动化授权（\(permission)）")
        }
        guard let script = NSAppleScript(source: """
        on showInformation(targetPath)
            set operationStage to "定位文件"
            try
                set targetFile to POSIX file targetPath as alias
                tell application "Finder"
                    set operationStage to "读取简介窗口"
                    set detailWindow to information window of targetFile
                    set operationStage to "打开简介窗口"
                    open detailWindow
                    set operationStage to "前置简介窗口"
                    set index of detailWindow to 1
                    activate
                    set operationStage to "确认简介窗口"
                    return visible of detailWindow
                end tell
            on error errorMessage number errorNumber
                error (operationStage & "：" & errorMessage) number errorNumber
            end try
        end showInformation
        """) else { throw LayoutError.invalid("无法创建 Finder 简介操作") }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "showInformation"), forKeyword: AEKeyword(keyASSubroutineName))
        let arguments = NSAppleEventDescriptor.list()
        arguments.insert(NSAppleEventDescriptor(string: url.path), at: 1)
        event.setParam(arguments, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        let result = script.executeAppleEvent(event, error: &error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int
            if code == -1743 { throw LayoutError.invalid("Finder 自动化权限未获允许。请在系统设置 → 隐私与安全性 → 自动化中允许 Back2Launch 控制 Finder，再重试。") }
            throw LayoutError.invalid("Finder 简介失败：\(error[NSAppleScript.errorMessage] ?? error)（\(code.map(String.init) ?? "未知错误码")）")
        }
        guard result.booleanValue else { throw LayoutError.invalid("Finder 未确认简介窗口已显示") }
    }
}
