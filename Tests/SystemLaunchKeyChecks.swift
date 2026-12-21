import AppKit

@main struct SystemLaunchKeyChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run(); print("PASS: system launch-key classification, repeat/release ownership, migration, persistence and transaction rollback") }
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

        var layout = Layout(); layout.systemLaunchKey = true
        let encoded = try JSONEncoder().encode(layout)
        let decoded = try JSONDecoder().decode(Layout.self, from: encoded).validated()
        try check(decoded.systemLaunchKey, "开关必须保存")
        var legacy = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        legacy.removeValue(forKey: "systemLaunchKey")
        let old = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)).validated()
        try check(!old.systemLaunchKey, "旧布局不能自动接管系统键")
        legacy["systemLaunchKey"] = "true"
        do { _ = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)); throw LayoutError.invalid("错误类型被接受") }
        catch is DecodingError { }

        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let store = Store(stateURL: directory.appendingPathComponent("layout.json"))
        var transitions: [Bool] = []
        store.onSystemLaunchKeyChange = { transitions.append($0) }
        try store.updateSystemLaunchKey(true)
        let restored = Store(stateURL: store.stateURL)
        try check(restored.layout.systemLaunchKey && transitions == [true], "成功后发布并持久化")
        store.onSystemLaunchKeyChange = { if !$0 { throw LayoutError.invalid("registration failure") } }
        do { try store.updateSystemLaunchKey(false); throw LayoutError.invalid("注册错误被吞掉") }
        catch { try check(error.localizedDescription.contains("registration failure"), "保留服务错误") }
        try check(store.layout.systemLaunchKey, "服务失败必须保留已保存状态")

        let blocked = directory.appendingPathComponent("blocked")
        try Data("file".utf8).write(to: blocked)
        let broken = Store(stateURL: blocked.appendingPathComponent("layout.json"))
        transitions = []; broken.onSystemLaunchKeyChange = { transitions.append($0) }
        do { try broken.updateSystemLaunchKey(true); throw LayoutError.invalid("写入错误被吞掉") }
        catch { try check(!broken.layout.systemLaunchKey && transitions == [true,false], "保存失败回滚实际监听与内存状态") }
    }
}
