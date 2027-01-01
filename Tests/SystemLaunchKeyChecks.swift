import AppKit

@main struct SystemLaunchKeyChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run(); print("PASS: merged F4 launch-key classification, repeat/release ownership, legacy migration, non-modal reconnect issues and transaction rollback") }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        let codes: [Int64] = [129,130,131,177]
        var filter = SystemLaunchKeyFilter()
        for code in codes {
            try check(filter.handle(type: .keyDown, code: code, function: false, repeatKey: false) == .passThrough, "缺少系统功能标志必须透传")
            try check(filter.handle(type: .keyDown, code: code, function: true, repeatKey: false) == .activate, "系统启动台键首次按下触发")
            try check(filter.handle(type: .keyDown, code: code, function: true, repeatKey: true) == .consume, "长按重复不能再次开关")
            try check(filter.handle(type: .keyDown, code: code, function: true, repeatKey: false) == .consume, "同一次按下不得重复触发")
            try check(filter.handle(type: .keyUp, code: code, function: false, repeatKey: false) == .consume, "释放时功能标志变化也应消费配对事件")
            try check(filter.handle(type: .keyUp, code: code, function: true, repeatKey: false) == .passThrough, "不属于此监听的释放必须透传")
        }
        for code in Int64(0)...255 where !codes.contains(code) {
            try check(filter.handle(type: .keyDown, code: code, function: true, repeatKey: false) == .passThrough, "普通 F4 和其他键不能被系统入口接管")
        }
        try check(filter.handle(type: .keyDown, code: 131, function: true, repeatKey: true) == .consume, "中途接入长按不触发")
        filter.reset()
        try check(filter.handle(type: .keyDown, code: 131, function: true, repeatKey: false) == .activate, "重置后新按下可触发")
        let controller = SystemLaunchKeyController(); try controller.setEnabled(false)
        try check(!controller.isRunning, "关闭时不创建监听或请求权限")

        let layout = Layout()
        try check(layout.shortcut == "f4", "默认使用合并后的 F4（启动台键）选项")
        let encoded = try JSONEncoder().encode(layout)
        let json = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        try check(json["systemLaunchKey"] == nil, "布局不再输出独立的系统 F4 开关")
        let decoded = try JSONDecoder().decode(Layout.self, from: encoded).validated()
        try check(decoded.shortcut == "f4", "F4（启动台键）选择必须保存")
        var legacy = json
        legacy["shortcut"] = "optionSpace"
        legacy["systemLaunchKey"] = true
        let migrated = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)).validated()
        try check(migrated.shortcut == "f4", "旧版单独勾选系统 F4 键必须迁移为合并 F4 选项")
        legacy["systemLaunchKey"] = false
        let kept = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)).validated()
        try check(kept.shortcut == "optionSpace", "旧版未勾选系统 F4 键时保留原快捷键")
        legacy.removeValue(forKey: "systemLaunchKey")
        let old = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)).validated()
        try check(old.shortcut == "optionSpace", "缺少旧字段时保留新快捷键设置")
        legacy["systemLaunchKey"] = "true"
        do { _ = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)); throw LayoutError.invalid("错误类型被接受") }
        catch is DecodingError { }

        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let store = Store(stateURL: directory.appendingPathComponent("layout.json"))
        var shortcuts: [KeyShortcut?] = []
        var transitions: [Bool] = []
        store.onShortcutChange = { shortcuts.append($0) }
        store.onSystemLaunchKeyChange = { transitions.append($0) }
        try store.updateShortcut("optionSpace")
        try check(store.layout.shortcut == "optionSpace" && transitions == [false] && store.systemLaunchKeyIssue == nil,
                  "切到其他快捷键应关闭 F4 启动台键监听")
        try check(Store(stateURL: store.stateURL).layout.shortcut == "optionSpace", "快捷键修改应已持久化")

        store.onSystemLaunchKeyChange = { enabled in
            transitions.append(enabled)
            if enabled { throw LayoutError.invalid("permission revoked") }
        }
        try store.updateShortcut("f4")
        try check(store.layout.shortcut == "f4" && transitions.last == true && store.error == nil &&
                  store.systemLaunchKeyIssue?.contains("permission revoked") == true && !store.systemLaunchKeyRunning,
                  "F4 监听权限不足只记录设置内常驻提示，不阻断选择也不弹全局错误")
        try check(Store(stateURL: store.stateURL).layout.shortcut == "f4", "合并 F4 选项应已持久化")

        store.onSystemLaunchKeyChange = { enabled in
            transitions.append(enabled)
            store.systemLaunchKeyRunning = enabled
        }
        store.reconnectSystemLaunchKey()
        try check(transitions.last == true && store.systemLaunchKeyIssue == nil && store.systemLaunchKeyRunning,
                  "权限恢复后重新连接应清除提示并同步运行状态")

        let startup = Store(stateURL: directory.appendingPathComponent("startup.json"))
        startup.onSystemLaunchKeyChange = { _ in throw LayoutError.invalid("startup permission missing") }
        startup.reconnectSystemLaunchKey()
        try check(startup.error == nil && startup.systemLaunchKeyIssue?.contains("startup permission missing") == true && !startup.systemLaunchKeyRunning,
                  "启动期权限撤销不能弹全局错误")

        let blocked = directory.appendingPathComponent("blocked")
        try Data("file".utf8).write(to: blocked)
        let broken = Store(stateURL: blocked.appendingPathComponent("layout.json"))
        shortcuts = []; transitions = []
        broken.onShortcutChange = { shortcuts.append($0) }
        broken.onSystemLaunchKeyChange = { transitions.append($0) }
        do { try broken.updateShortcut("optionSpace"); throw LayoutError.invalid("写入错误被吞掉") }
        catch LayoutError.invalid(let message) where message == "写入错误被吞掉" { throw LayoutError.invalid(message) }
        catch {
            let rolledBack = shortcuts == [KeyShortcut(keyCode: 49, modifiers: KeyShortcut.option, label: "空格"),
                                           KeyShortcut(keyCode: 118, modifiers: 0, label: "F4")]
            try check(broken.layout.shortcut == "f4" && rolledBack, "保存失败应回滚快捷键监听与内存状态")
        }
    }
}
