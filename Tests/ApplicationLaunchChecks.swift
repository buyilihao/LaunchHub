import AppKit

@main struct ApplicationLaunchChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        var completions: [ApplicationLaunching.Completion] = []
        var events: [String] = []
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("layout.json")
        let store = Store(stateURL: url, openApplication: { _, completion in
            events.append("open")
            completions.append(completion)
        })
        let rootApp = "/Applications/RootFixture.app"
        let folderApp = "/Applications/FolderFixture.app"
        store.apps = Dictionary(uniqueKeysWithValues: [rootApp, folderApp].map {
            ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0))
        })
        store.layout.order = [rootApp, folderApp]
        store.layout.group([folderApp], name: "Fixture")
        let folder = store.layout.folders[0].id
        var dismissals = 0
        var restorations = 0
        store.dismiss = {
            events.append("dismiss"); dismissals += 1
            store.presented = false; store.recordHidden()
        }
        store.restoreAfterFailedLaunch = {
            restorations += 1; store.prepareForPresentation(); store.presented = true
        }
        func show() { store.prepareForPresentation(); store.presented = true }

        show()
        store.activate(rootApp)
        try check(events == ["dismiss", "open"] && !store.presented,
                  "启动回调未完成时已收起主页面，且必须先收起再请求启动")
        try check(store.layout.lastOpened[rootApp] == nil, "不能把未完成请求记录为成功")
        show()
        completions.removeFirst()(nil)
        try check(store.presented && dismissals == 1, "迟到的成功回调不能关闭用户重新打开的启动台")
        let saved = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url))
        try check(saved.lastOpened[rootApp] != nil, "成功后持久化打开记录")

        events = []
        store.activate(folder)
        try check(store.openFolder == folder && events.isEmpty && store.presented, "打开文件夹不能调用系统启动或收起窗口")
        store.activate(folderApp)
        try check(events == ["dismiss", "open"] && !store.presented, "文件夹内应用同样立即收起窗口")
        let failure = NSError(domain: "LaunchChecks", code: 42, userInfo: [NSLocalizedDescriptionKey: "launch denied"])
        completions.removeFirst()(failure)
        try check(restorations == 1 && store.presented && store.error?.contains("launch denied") == true,
                  "失败后恢复界面并保留系统错误")
        try check(store.layout.lastOpened[folderApp] == nil, "启动失败不能写入成功记录")

        store.error = nil
        store.activate(folderApp)
        show()
        store.dismiss?()
        completions.removeFirst()(failure)
        try check(restorations == 1 && !store.presented && store.error != nil,
                  "旧会话失败不能重新弹出用户已关闭的启动台，错误仍保留")

        show()
        store.activate(folderApp)
        show()
        store.activate(rootApp)
        completions.removeFirst()(failure)
        try check(restorations == 1 && !store.presented, "旧启动失败不能打断更新的应用启动")
        completions.removeFirst()(nil)
        let beforeMissing = events.count
        store.activate("/Applications/MissingFixture.app")
        try check(events.count == beforeMissing && store.error?.contains("应用不存在") == true,
                  "不存在的应用报错且不隐藏或发送启动请求")
        print("PASS: immediate root/folder handoff, delayed success, failure recovery, stale callbacks, launch history")
    }
}
