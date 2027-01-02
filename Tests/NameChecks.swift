import AppKit

@main struct NameChecks {
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func check(_ condition: Bool, _ message: String = "名称检查失败") throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    @MainActor static func run() throws {
        try searchRelevance(URL(fileURLWithPath: CommandLine.arguments[1]))
        try searchOrdering(URL(fileURLWithPath: CommandLine.arguments[1]))
        var cache = NameSearchCache()
        var transformations = 0
        let english = Locale(identifier: "en_US"), turkish = Locale(identifier: "tr_TR")
        func transform(_ name: String, _ locale: Locale) -> String {
            transformations += 1
            return NameSearch.text(name, locale: locale)
        }
        cache.synchronize(aliases: [:], applicationIDs: ["app"], locale: english, transform: transform)
        try check(transformations == 0, "没有别名时不转写")
        cache.synchronize(aliases: ["app": "清理助手"], applicationIDs: ["app"], locale: english, transform: transform)
        for _ in 0..<10 { cache.synchronize(aliases: ["app": "清理助手"], applicationIDs: ["app"], locale: english, transform: transform) }
        try check(transformations == 1 && cache.text(for: "app")?.contains("qingli") == true, "逐字输入复用同一别名转写")
        cache.synchronize(aliases: ["app": "新的名称"], applicationIDs: ["app"], locale: english, transform: transform)
        try check(transformations == 2 && cache.text(for: "app")?.contains("qingli") == false, "重命名或导入替换旧转写")
        cache.synchronize(aliases: ["app": "新的名称"], applicationIDs: ["app"], locale: turkish, transform: transform)
        try check(transformations == 3, "语言环境改变重新转写")
        cache.synchronize(aliases: ["app": "新的名称"], applicationIDs: [], locale: turkish, transform: transform)
        try check(cache.text(for: "app") == nil, "移除应用清理别名缓存")
        cache.synchronize(aliases: ["app": "新的名称"], applicationIDs: ["app"], locale: turkish, transform: transform)
        cache.synchronize(aliases: [:], applicationIDs: ["app"], locale: turkish, transform: transform)
        try check(transformations == 4 && cache.text(for: "app") == nil, "恢复原名清理缓存")
        let stateURL = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("layout.json")
        let store = Store(stateURL: stateURL)
        let a = "/Applications/A.app", z = "/Applications/Z.app"
        store.layout.order = [a, z]
        store.apps = [
            a: Application(id: a, name: "Alpha", icon: NSImage(), searchText: "Alpha"),
            z: Application(id: z, name: "Zulu", icon: NSImage(), searchText: "Zulu")
        ]
        store.rename(a)
        store.finishApplicationRename(a, value: "清理助手")
        try check(store.error == nil && store.name(a) == "清理助手")
        for query in ["清理", "qingli", "qlzs", "Alpha"] {
            store.query = query
            try check(store.visible == [a], "原名、别名、拼音和首字母均应命中")
        }
        let loaded = Store(stateURL: stateURL)
        try check(loaded.layout.aliases[a] == "清理助手" && loaded.error == nil)
        store.rename(a); store.finishApplicationRename(a, value: nil)
        try check(store.name(a) == "清理助手", "取消编辑不能改变名称")
        store.rename(z); store.finishApplicationRename(z, value: "Aardvark")
        // Use two Latin names: Chinese-vs-Latin order varies by the user's locale.
        store.rename(a); store.finishApplicationRename(a, value: "Zebra")
        store.query = ""; store.layout.sort = "name"
        try check(store.visible == [z,a], "名称排序必须使用显示名称")
        store.rename(a); store.finishApplicationRename(a, value: "")
        try check(store.name(a) == "Alpha" && store.layout.aliases[a] == nil)
        store.query = "qlzs"
        try check(store.visible.isEmpty, "恢复原名后不能继续命中旧别名")
        try check(store.apps[a]?.name == "Alpha" && store.apps[a]?.id == a, "别名不能重命名实际应用")
        store.query = ""; store.layout.sort = "custom"
        store.layout.order = ["folder"]
        store.layout.folders = [Folder(id: "folder", name: "工具", apps: [a, z])]
        store.activate("folder")
        try check(store.focusedItem == nil && store.keyboardFocus == nil, "展开文件夹不默认选中首个成员")
        store.rename("folder")
        try check(store.isRenaming && !store.beginLongPressUninstall(), "编辑文件夹名称时不能进入卸载模式")
        store.finishFolderRename("folder", value: "  办公工具  ")
        try check(store.name("folder") == "办公工具" && store.openFolder == "folder" && store.focusedItem == nil,
                  "提交文件夹名称保留展开位置且不产生默认焦点")
        let folderReload = Store(stateURL: stateURL)
        try check(folderReload.name("folder") == "办公工具" && folderReload.error == nil, "文件夹名称必须持久化")
        store.rename("folder"); store.finishFolderRename("folder", value: nil)
        try check(store.name("folder") == "办公工具" && !store.isRenaming, "取消文件夹编辑保留原名")
        store.rename("folder"); store.finishFolderRename("folder", value: " \n ")
        try check(store.error != nil && store.name("folder") == "办公工具", "空文件夹名称明确报错且不修改布局")
        store.error = nil
        let blockedURL = stateURL.deletingLastPathComponent().appendingPathComponent("not-a-directory")
        try Data("occupied".utf8).write(to: blockedURL)
        let blocked = Store(stateURL: blockedURL.appendingPathComponent("layout.json"))
        blocked.layout = store.layout; blocked.error = nil
        blocked.rename("folder"); blocked.finishFolderRename("folder", value: "不能保存")
        try check(blocked.error != nil && blocked.name("folder") == "办公工具", "写入失败不能发布未保存的名称")
        print("PASS: display-name editing, persistence, original/alias/pinyin/initial search, name ordering, cancel and restore")
        print("PASS: folder inline rename, no default focus, preserved location, persistence, cancel, empty-name rejection and write failure")
    }
    @MainActor static func searchRelevance(_ root: URL) throws {
        let store = Store(stateURL: root.appendingPathComponent("search-relevance.json"))
        let exact = "/Applications/Exact.app", prefix = "/Applications/Prefix.app", word = "/Applications/Word.app"
        let substring = "/Applications/Substring.app", alias = "/Applications/Alias.app", pinyin = "/Applications/Pinyin.app"
        store.apps = [
            exact: Application(id: exact, name: "App", icon: NSImage(), searchText: NameSearch.text("App")),
            prefix: Application(id: prefix, name: "App Store", icon: NSImage(), searchText: NameSearch.text("App Store")),
            word: Application(id: word, name: "Photo App", icon: NSImage(), searchText: NameSearch.text("Photo App")),
            substring: Application(id: substring, name: "Reapply", icon: NSImage(), searchText: NameSearch.text("Reapply")),
            alias: Application(id: alias, name: "Zulu", icon: NSImage(), searchText: NameSearch.text("Zulu")),
            pinyin: Application(id: pinyin, name: "清理助手", icon: NSImage(), searchText: NameSearch.text("清理助手"))
        ]
        store.layout.order = [substring, word, prefix, exact, alias, pinyin]
        store.layout.aliases[alias] = "App"
        store.query = "app"
        try check(store.visible == [alias, exact, prefix, word, substring],
                  "搜索应按完全匹配、前缀、词首、子串排序且别名与原名称同等权重：\(store.visible)")
        store.query = "zulu"
        try check(store.visible == [alias], "设置别名后仍应能按原名称精确命中")
        store.query = "qlzs"
        try check(store.visible == [pinyin], "拼音首字母应命中对应应用")
        store.query = "清理"
        try check(store.visible == [pinyin], "中文前缀应命中对应应用")
        print("PASS: search relevance exact/prefix/word-start/substring tiers, alias parity and pinyin initials")
    }
    @MainActor static func searchOrdering(_ root: URL) throws {
        var cache = SearchOrderCache(), comparisons = 0, sources = 0
        func source() -> [String] { sources += 1; return ["c", "a", "b"] }
        func compare(_ a: String, _ b: String) -> Bool { comparisons += 1; return a < b }
        let english = Locale(identifier: "en_US"), turkish = Locale(identifier: "tr_TR")
        try check(cache.ordered(source(), locale: english, by: compare) == ["a", "b", "c"])
        let initialComparisons = comparisons
        for _ in 0..<20 { _ = cache.ordered(source(), locale: english, by: compare) }
        try check(comparisons == initialComparisons && sources == 1 && cache.buildCount == 1, "缓存命中不重新构建输入或排序")
        _ = cache.ordered(source(), locale: turkish, by: compare)
        try check(comparisons > initialComparisons && sources == 2 && cache.buildCount == 2, "语言环境变化重新排序")

        let store = Store(stateURL: root.appendingPathComponent("search-order.json"))
        let a = "/Applications/A.app", b = "/Applications/B.app", c = "/Applications/C.app", d = "/Applications/D.app"
        let folder = Folder(id: "search-folder", name: "App folder", apps: [b, a])
        store.layout.order = [folder.id, c]
        store.layout.folders = [folder]
        store.apps = [a: Application(id: a, name: "Alpha", icon: NSImage(), added: Date(timeIntervalSince1970: 10), searchText: "App Alpha"),
                      b: Application(id: b, name: "Beta", icon: NSImage(), added: Date(timeIntervalSince1970: 30), searchText: "App Beta"),
                      c: Application(id: c, name: "Gamma", icon: NSImage(), added: Date(timeIntervalSince1970: 20), searchText: "App Gamma")]
        var builds = 0
        func expect(_ ids: [String], rebuild: Bool = false) throws {
            if rebuild { builds += 1 }
            try check(store.visible == ids && store.displayedPages.flatMap { $0 } == ids, "搜索排序结果或分页不正确：\(store.visible)")
            try check(store.searchOrderBuildCount == builds, "搜索排序缓存失效范围不正确")
        }
        store.query = "a"; try expect([a, b, c], rebuild: true)
        for query in ["ap", "app", "App "] { store.query = query; try expect([a, b, c]) }
        store.query = "unmatched"; try expect([])
        store.query = "app"; try expect([a, b, c])
        store.layout.descending = true; try expect([c, b, a], rebuild: true)
        store.layout.descending = false; store.layout.sort = "used"
        store.layout.lastOpened = [a: Date(timeIntervalSince1970: 10), b: Date(timeIntervalSince1970: 30), c: Date(timeIntervalSince1970: 30)]
        try expect([b, c, a], rebuild: true)
        store.layout.lastOpened[a] = Date(timeIntervalSince1970: 40); try expect([a, b, c], rebuild: true)
        store.layout.hidden.insert(b); try expect([a, c])
        store.layout.showHiddenInSearch = true; try expect([a, b, c])
        store.layout.rows = 2; store.layout.folders[0].name = "Renamed"; store.openFolder = folder.id
        try expect([a, b, c])
        store.layout.sort = "added"; try expect([b, c, a], rebuild: true)
        store.layout.lastOpened[c] = Date(); try expect([b, c, a])
        store.apps[a]?.added = Date(timeIntervalSince1970: 50); try expect([a, b, c], rebuild: true)
        store.layout.sort = "name"; store.layout.aliases[a] = "Zulu"; try expect([b, c, a], rebuild: true)
        store.layout.aliases = [:]; try expect([a, b, c], rebuild: true)
        store.apps[d] = Application(id: d, name: "Aardvark", icon: NSImage(), searchText: "App Aardvark")
        try expect([d, a, b, c], rebuild: true)
        store.apps.removeValue(forKey: d); try expect([a, b, c], rebuild: true)
        store.apps[a]?.name = "Omega"; try expect([b, c, a], rebuild: true)
        store.query = ""; store.layout.sort = "custom"; store.layout.hidden = []; store.openFolder = folder.id
        try check(store.visible == [b, a], "空查询仍使用文件夹的自定义成员顺序")
        store.query = "app"; try expect([b, c, a], rebuild: true)
        try check(!store.visible.contains(folder.id), "搜索跨文件夹查找应用，不能混入文件夹本身")
        print("PASS: search-order reuse, locale, custom/name/used/added sorting, ties, direction, aliases, app changes, hidden and folder semantics")
    }
}
