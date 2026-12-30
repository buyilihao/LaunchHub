import AppKit

@main struct LauncherDockChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run(); print("PASS: dock visibility, incremental option toggling, duplicate suppression, forced reapply and restoration") }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        var options: NSApplication.PresentationOptions = [.autoHideMenuBar]
        var writes = 0
        let dock = LauncherDock(options: { options }, apply: { next in
            writes += 1
            options = next
        })
        dock.setHidden(false)
        try check(writes == 0 && !dock.hidden && options == [.autoHideMenuBar], "未隐藏时恢复请求不应改写系统选项")

        dock.setHidden(true)
        try check(writes == 1 && dock.hidden && options.contains(.hideDock) && options.contains(.autoHideMenuBar),
                  "隐藏程序坞必须只增量添加 hideDock 并保留其余展示选项")
        dock.setHidden(true)
        try check(writes == 1, "重复隐藏请求不应反复写入系统选项")

        dock.setHidden(true, force: true)
        try check(writes == 2 && dock.hidden && options.contains(.hideDock),
                  "激活或窗口获焦时的强制同步应重新下发 hideDock")

        dock.setHidden(false)
        try check(writes == 3 && !dock.hidden && !options.contains(.hideDock) && options.contains(.autoHideMenuBar),
                  "恢复程序坞必须移除 hideDock 且保留其他选项")
        dock.setHidden(false)
        try check(writes == 3, "重复恢复请求不应反复写入系统选项")

        dock.setHidden(true)
        dock.setHidden(false)
        try check(writes == 5 && !options.contains(.hideDock) && !dock.hidden,
                  "退出前恢复后所有展示选项应回到初始状态")
    }
}
