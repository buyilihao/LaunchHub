import AppKit

@main struct UninstallModeChecks {
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func run() throws {
        let store = Store(stateURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("layout.json"))
        try check(!store.uninstallMode, "未按 Option 时没有卸载角标")
        store.updateModifiers(.option)
        try check(store.uninstallMode, "Option 进入卸载模式")
        store.query = "App"
        try check(store.uninstallMode, "搜索结果也支持卸载模式")
        for flags: NSEvent.ModifierFlags in [.command, .control, .shift, [.option, .command], [.option, .control], [.option, .shift], []] {
            store.updateModifiers(flags)
            try check(!store.uninstallMode, "释放或其他组合键不能维持卸载模式")
        }
        store.updateModifiers([.option, .capsLock])
        try check(store.uninstallMode, "大写锁定不影响 Option")
        store.layout.optionUninstall = false
        try check(!store.uninstallMode, "关闭设置后不响应 Option")
        store.save()
        let restored = Store(stateURL: store.stateURL)
        try check(restored.error == nil && !restored.layout.optionUninstall, "开关写入布局后可恢复")
        store.layout.optionUninstall = true
        for key in [\Store.settings, \Store.reorganizing, \Store.recordingShortcut, \Store.showingInformation] {
            store[keyPath: key] = true
            try check(!store.uninstallMode, "模态操作不能显示卸载角标")
            store[keyPath: key] = false
        }
        store.renamingApp = "/Applications/Fixture.app"
        try check(!store.uninstallMode, "重命名不进入卸载模式")
        store.renamingApp = nil; store.error = "diagnostic"
        try check(!store.uninstallMode, "错误提示不能响应卸载手势")
        store.error = nil; store.dragging = ["/Applications/Fixture.app"]
        try check(!store.uninstallMode, "内部拖动不能出现可点击卸载角标")
        store.dragging = []
        let before = store.layout
        store.trash("/Applications/Fixture.app")
        try check(store.uninstallRequest?.id == "/Applications/Fixture.app" && !store.uninstallMode && store.layout == before, "角标只打开预览请求，不修改布局或删除文件")
        store.uninstallRequest = nil
        store.updateModifiers([])
        try check(!store.uninstallMode, "窗口隐藏或失焦后清除状态")

        store.layout.optionUninstall = false
        store.selection = ["/Applications/Fixture.app"]
        try check(store.beginLongPressUninstall() && store.uninstallMode && store.selection.isEmpty, "长按独立于 Option 设置并结束多选")
        store.updateModifiers([])
        try check(store.uninstallMode, "松开鼠标后的持续模式不依赖修饰键")
        store.trash("/Applications/Fixture.app")
        try check(!store.uninstallMode && store.longPressUninstall, "卸载预览暂时抑制角标")
        store.uninstallRequest = nil
        try check(store.uninstallMode, "取消预览后返回持续模式")
        let query = store.query
        store.endUninstallMode()
        try check(!store.uninstallMode && store.query == query, "退出卸载模式不清空搜索")
        store.settings = true
        try check(!store.beginLongPressUninstall() && !store.longPressUninstall, "设置期间拒绝长按")
        store.settings = false
        _ = store.beginLongPressUninstall()
        store.recordHidden()
        try check(!store.uninstallMode && !store.longPressUninstall, "关闭启动台清除持续模式")

        let system = "/System/Applications/Calendar.app", third = "/Applications/Third.app"
        let systemByPath = "/System/Applications/Notes.app"
        store.apps = [
            system: Application(id: system, name: "Calendar", icon: NSImage(), searchText: "Calendar", isSystem: true),
            systemByPath: Application(id: systemByPath, name: "Notes", icon: NSImage(), searchText: "Notes"),
            third: Application(id: third, name: "Third", icon: NSImage(), searchText: "Third", isSystem: false)
        ]
        try check(!store.canUninstall(system) && !store.canUninstall(systemByPath) && store.canUninstall(third),
                  "系统应用不可卸载，普通应用可卸载")
        let beforeSystemTrash = store.layout
        store.trash(system); store.trash(systemByPath)
        try check(store.uninstallRequest == nil && store.error == nil && store.layout == beforeSystemTrash,
                  "系统应用不能发起卸载、修改布局或弹出错误")
        store.trash(third)
        try check(store.uninstallRequest?.id == third && !store.uninstallMode, "普通应用可打开卸载预览")
        store.uninstallRequest = nil
        store.apps = [:]
        store.trash("/System/Applications/Unknown.app")
        try check(store.uninstallRequest == nil && store.error == nil, "未加载的系统路径同样不能发起卸载")

        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Layout())) as! [String: Any]
        legacy.removeValue(forKey: "optionUninstall")
        let migrated = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)).validated()
        try check(migrated.optionUninstall, "旧布局启用新增 Option 手势")
        legacy["optionUninstall"] = "invalid"
        do { _ = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)); throw LayoutError.invalid("错误类型被接受") }
        catch DecodingError.typeMismatch { }
        print("PASS: Option and persistent long-press modes, release/exit/hide lifecycle, modal suppression, preview-only action and setting migration")
    }
}
