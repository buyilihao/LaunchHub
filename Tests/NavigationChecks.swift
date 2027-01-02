import AppKit
import Combine
import SwiftUI

@main struct NavigationChecks {
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func run() throws {
        for policy in PageReturnPolicy.allCases {
            var layout = Layout(); layout.pageReturnPolicy = policy
            let restored = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)).validated()
            try check(restored.pageReturnPolicy == policy, "返回策略应完整保存")
            if policy.rawValue > 0 {
                try check(!policy.shouldReturn(after: Double(policy.rawValue) - 0.01), "到时前不返回")
                try check(policy.shouldReturn(after: Double(policy.rawValue)), "到时后返回")
            }
        }
        try check(PageReturnPolicy.always.shouldReturn(after: 0), "始终应立即返回")
        try check(!PageReturnPolicy.never.shouldReturn(after: 1000000), "从不应保留位置")
        for legacy in [true, false] {
            var layout = Layout(); layout.resetPage = legacy
            var data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layout)) as! [String: Any]
            data.removeValue(forKey: "resetPageDelay")
            let decoded = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: data)).validated()
            try check(decoded.pageReturnPolicy == (legacy ? .always : .never), "旧开关必须按原意迁移")
        }
        var invalid = Layout(); invalid.resetPageDelay = 7
        do { _ = try invalid.validated(); throw NSError(domain: "invalid policy accepted", code: 1) } catch LayoutError.invalid { }

        let store = Store(stateURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("layout.json"))
        let paths = (0..<20).map { "/Applications/Fixture\($0).app" }
        store.layout.columns = 3; store.layout.rows = 2
        store.layout.order = Array(paths.prefix(12)) + ["folder"]
        store.layout.folders = [Folder(id: "folder", name: "Tools", apps: Array(paths.suffix(8)))]
        store.apps = Dictionary(uniqueKeysWithValues: paths.map { ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0)) })
        store.layout.pageReturnPolicy = .seconds5
        store.prepareForPresentation(at: 0); store.page = 2
        store.recordHidden(at: 10); store.prepareForPresentation(at: 14.99)
        try check(store.page == 2, "短时重开保留页面")
        store.recordHidden(at: 20); store.recordHidden(at: 24); store.prepareForPresentation(at: 25)
        try check(store.page == 0, "重复隐藏不能延长等待时间")

        store.layout.pageReturnPolicy = .never; store.page = 2
        store.activate("folder"); store.page = 1
        store.query = "Fixture13"
        try check(store.page == 0, "搜索结果从第一页开始")
        store.prepareForPresentation(at: 30)
        try check(store.query == "Fixture13", "已显示时重复激活不能清空搜索")
        store.recordHidden(at: 40); store.prepareForPresentation(at: 10000)
        try check(store.query.isEmpty && store.openFolder == "folder" && store.page == 1, "重开清空搜索但恢复文件夹内位置")
        store.closeFolder()
        try check(store.openFolder == nil && store.page == 2, "关闭文件夹应回到原根页面")
        var dismissals = 0
        store.dismiss = { dismissals += 1 }
        store.activate("folder"); store.page = 1
        try check(store.handleEscape() && store.openFolder == nil && store.page == 2 && dismissals == 0, "无文本焦点时 Escape 返回原根页面，不隐藏启动台")
        store.query = "Fixture13"
        try check(store.handleEscape() && store.query.isEmpty && dismissals == 0, "Escape 优先清除搜索")
        try check(store.beginLongPressUninstall(), "进入卸载模式")
        try check(store.handleEscape() && !store.uninstallMode && dismissals == 0, "Escape 优先退出卸载模式")
        store.settings = true
        try check(!store.handleEscape() && dismissals == 0, "设置表单保留原生 Escape")
        store.settings = false; store.renamingFolder = "folder"
        try check(!store.handleEscape() && dismissals == 0, "重命名保留原生取消")
        store.renamingFolder = nil
        try check(store.handleEscape() && dismissals == 1, "根页面 Escape 隐藏启动台")
        store.query = "Fixture1"; store.query = ""
        try check(store.page == 2, "取消搜索应恢复原浏览位置")
        store.query = "Fixture"; store.returnToHome()
        store.query = "Fixture1"; store.query = ""
        try check(store.openFolder == nil && store.page == 0, "回到首页或导入布局必须清除旧搜索位置")

        store.layout.pageReturnPolicy = .always; store.activate("folder"); store.page = 1
        store.recordHidden(at: 10001); store.prepareForPresentation(at: 10001)
        try check(store.openFolder == nil && store.page == 0, "始终回到首页应退出文件夹")
        store.layout.pageReturnPolicy = .never; store.page = 2; store.recordHidden(at: 10002)
        store.layout.order = [paths[0]]; store.layout.folders = []
        store.prepareForPresentation(at: 10003)
        try check(store.page == 0, "内容减少后恢复位置必须限制到现存页面")

        store.layout.order = paths; store.returnToHome()
        var pagePublications = 0
        var focusPublications = 0
        let pageObservation = store.$page.dropFirst().sink { _ in pagePublications += 1 }
        let focusObservation = store.$keyboardFocus.dropFirst().sink { _ in focusPublications += 1 }
        for _ in 0..<30 { try check(!store.turnPage(-1), "首页向前滚动不翻页") }
        try check(pagePublications == 0 && focusPublications == 0, "页边界滚轮不得重复发布页面或焦点")
        try check(store.turnPage(1) && store.page == 1, "一刻度进入下一页")
        try check(pagePublications == 1 && focusPublications == 0, "正常翻页不重复发布空焦点")
        try check(store.turnPage(-1) && store.page == 0, "立即反向返回，不等待冷却")
        store.page = store.displayedPages.count - 1
        let publicationsAtLastPage = pagePublications
        for _ in 0..<30 { try check(!store.turnPage(1), "末页向后滚动不翻页") }
        try check(pagePublications == publicationsAtLastPage, "末页滚轮不得使网格反复刷新")
        pageObservation.cancel(); focusObservation.cancel()
        store.returnToHome()
        store.navigateGrid(keyCode: 124)
        try check(store.focusedItem == paths[0] && store.selection.isEmpty, "首次方向键选中本页首项且不进入多选模式")
        store.navigateGrid(keyCode: 124); store.navigateGrid(keyCode: 125)
        try check(store.focusedItem == paths[4], "向右一项后向下一行")
        store.navigateGrid(keyCode: 125)
        try check(store.focusedItem == paths[7] && store.page == 1, "向下越过页边界应切换页面")
        store.navigateGrid(keyCode: 126); store.navigateGrid(keyCode: 123)
        try check(store.focusedItem == paths[3] && store.page == 0, "反向跨页应保留目标位置")
        store.page = 2
        try check(store.focusedItem == nil && store.keyboardTarget == paths[12], "鼠标切页清除旧焦点，回车目标来自当前页")
        store.navigateGrid(keyCode: 126)
        try check(store.focusedItem == paths[12], "新页无焦点时向上也先选本页首项")
        store.keyboardFocus = paths.last; store.page = 3; store.keyboardFocus = paths.last
        store.navigateGrid(keyCode: 125); store.navigateGrid(keyCode: 124)
        try check(store.focusedItem == paths.last, "末项不向第一页回绕")
        store.returnToHome(); store.navigateGrid(keyCode: 123); store.navigateGrid(keyCode: 126)
        try check(store.focusedItem == paths.first, "首项向左或向上不能越界")

        store.query = "Fixture"
        let searchOrder = store.visible
        try check(store.focusedItem == nil && store.selection.isEmpty, "搜索不默认选中首个结果")
        try check(store.keyboardTarget == searchOrder.first, "未移动焦点时回车仍指向首个结果")
        store.navigateGrid(keyCode: 125)
        try check(store.focusedItem == searchOrder.first, "搜索向下首次按键选中首个结果")
        store.navigateGrid(keyCode: 125)
        try check(store.focusedItem == searchOrder[1], "搜索向下逐项而非逐行移动")
        store.navigateGrid(keyCode: 123)
        try check(store.focusedItem == searchOrder[1], "搜索左右键保留给文本光标")
        store.navigateGrid(keyCode: 126)
        try check(store.focusedItem == searchOrder.first, "搜索向上返回前一项")
        store.query = "no-such-result"; store.navigateGrid(keyCode: 125)
        try check(store.focusedItem == nil && store.keyboardTarget == nil, "空结果不能激活应用")

        store.query = ""; store.layout.sort = "custom"; store.layout.pageStarts = [paths[0], paths[2], paths[8]]
        store.returnToHome(); store.navigateGrid(keyCode: 124); store.navigateGrid(keyCode: 124); store.navigateGrid(keyCode: 124)
        try check(store.focusedItem == paths[2] && store.page == 1, "导入短页按真实边界跨页")
        store.selection = [paths[4], paths[5]]
        store.navigateGrid(keyCode: 124)
        try check(store.selection.isEmpty && store.focusedItem == paths[5], "方向键从多选首项继续并退出批量模式")
        store.layout.scrolling = true; store.returnToHome(); store.keyboardFocus = paths[5]
        store.navigateGrid(keyCode: 125)
        try check(store.focusedItem == paths[8] && store.page == 0, "滚动模式使用连续网格，不改变分页状态")
        store.returnToHome()
        try check(store.focusedItem == nil, "回首页须清除键盘焦点")

        // Hiding and unhiding applications must keep the user on the current page.
        let hideDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
        let hideURL = hideDirectory.appendingPathComponent("hide-page.json")
        let hideStore = Store(stateURL: hideURL)
        hideStore.layout.columns = 3; hideStore.layout.rows = 2
        hideStore.layout.order = Array(paths.prefix(13))
        hideStore.apps = Dictionary(uniqueKeysWithValues: paths.map { ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0)) })
        hideStore.page = 1
        var hidePageChanges = 0
        let hidePageObservation = hideStore.$page.dropFirst().sink { _ in hidePageChanges += 1 }
        try check(hideStore.hideApplications([paths[7]]), "隐藏第二页单个应用应成功")
        try check(hideStore.page == 1 && hidePageChanges == 0 && hideStore.currentItems == [paths[6], paths[8], paths[9], paths[10], paths[11], paths[12]],
                  "第二页隐藏单个应用应在第二页就地刷新，即使总页数从 3 页减为 2 页")
        try check(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: hideURL)) == hideStore.layout, "隐藏状态必须持久化")
        hideStore.selection = [paths[8], paths[9]]
        try check(hideStore.hideApplications(hideStore.selection), "第二页批量隐藏应成功")
        try check(hideStore.page == 1 && hidePageChanges == 0 && hideStore.selection.isEmpty && hideStore.currentItems == [paths[6], paths[10], paths[11], paths[12]],
                  "第二页批量隐藏应保留第二页并清空选择")
        try check(hideStore.unhideApplication(paths[7]) && hideStore.page == 1 && hidePageChanges == 0,
                  "取消隐藏也应保留当前页")
        try check(hideStore.hideApplications([paths[6], paths[7], paths[10], paths[11], paths[12]]) && hideStore.page == 0 && hideStore.displayedPages.count == 1,
                  "隐藏末页最后剩余应用后仅夹取到实际存在的最后一页")
        hidePageObservation.cancel()

        // Explicit short pages keep their page boundary when hiding apps on page 2.
        hideStore.layout.hidden = []; hideStore.layout.sort = "custom"; hideStore.layout.order = Array(paths.prefix(6))
        hideStore.layout.pageStarts = [paths[2], paths[4]]
        hideStore.page = 1
        try check(hideStore.hideApplications([paths[2]]) && hideStore.page == 1 && hideStore.currentItems == [paths[3]],
                  "短页布局隐藏第二页首项后仍应停留在第二页")
        try check(hideStore.hideApplications([paths[3]]) && hideStore.page == 1 && hideStore.currentItems == [paths[4], paths[5]],
                  "短页布局隐藏空第二页后顺位到现存第二页")

        // Hiding inside a multi-page folder preserves both the folder page and root page.
        let pagedFolder = Folder(id: "paged-folder", name: "工作", apps: Array(paths[6..<14]))
        hideStore.layout.hidden = []; hideStore.layout.pageStarts = nil
        hideStore.layout.folders = [pagedFolder]
        hideStore.layout.order = Array(paths[0..<6]) + [pagedFolder.id] + Array(paths[14..<20])
        hideStore.page = 1; hideStore.activate(pagedFolder.id); hideStore.page = 1
        try check(hideStore.hideApplications([paths[12]]) && hideStore.openFolder == pagedFolder.id && hideStore.page == 1 && hideStore.currentItems == [paths[13]],
                  "文件夹第二页隐藏应用应停留在文件夹第二页")
        try check(hideStore.hideApplications([paths[13]]) && hideStore.openFolder == pagedFolder.id && hideStore.page == 0 &&
                  hideStore.layout.folders.first?.apps == Array(paths[6..<12]) &&
                  hideStore.layout.order.contains(paths[12]) && hideStore.layout.order.contains(paths[13]),
                  "文件夹末页清空后夹取到文件夹第一页，隐藏成员移回顶层以便取消隐藏恢复")
        hideStore.closeFolder()
        try check(hideStore.openFolder == nil && hideStore.page == 1, "关闭文件夹后仍回到原主页面")

        // Hiding the last folder member from search results must not leave an empty shell folder.
        hideStore.layout.hidden = []; hideStore.layout.pageStarts = nil
        let shellFolder = Folder(id: "shell-folder", name: "空壳", apps: [paths[1]])
        hideStore.layout.folders = [shellFolder]
        hideStore.layout.order = [paths[0], shellFolder.id, paths[2]]
        hideStore.query = "Fixture"; hideStore.page = 0
        try check(hideStore.hideApplications([paths[1]]) && hideStore.layout.folders.isEmpty &&
                  !hideStore.layout.order.contains(shellFolder.id) && hideStore.layout.hidden.contains(paths[1]) &&
                  !hideStore.visible.contains(paths[1]) && !hideStore.visible.contains(shellFolder.id),
                  "从搜索结果隐藏文件夹最后成员应移除空壳文件夹且不残留空图块")
        _ = try hideStore.layout.validated()
        hideStore.query = ""

        // Hiding on page 2 of multi-page search results preserves search page and pre-search root page.
        hideStore.layout.hidden = []; hideStore.layout.folders = []; hideStore.layout.order = paths
        hideStore.page = 2; hideStore.query = "Fixture"; hideStore.page = 1
        try check(hideStore.hideApplications([paths[7]]) && hideStore.query == "Fixture" && hideStore.page == 1,
                  "多页搜索结果第二页隐藏应用应留在当前搜索页")
        hideStore.query = ""
        try check(hideStore.page == 2, "清空搜索后仍恢复搜索前的主页面")

        // Selecting only a folder does not persist or jump page.
        hideStore.layout.folders = [pagedFolder]; hideStore.layout.order = Array(paths[0..<6]) + [pagedFolder.id]
        hideStore.page = 1; hideStore.selection = [pagedFolder.id]
        try check(!hideStore.hideApplications(hideStore.selection) && hideStore.page == 1 && hideStore.selection.isEmpty,
                  "仅选中文件夹时隐藏不应跳页")

        // Persistence failure isolates layout, page and selection.
        let blockedHide = hideDirectory.appendingPathComponent("hide-blocked")
        try Data("occupied".utf8).write(to: blockedHide)
        let blockedStore = Store(stateURL: blockedHide.appendingPathComponent("layout.json"))
        blockedStore.layout.columns = 3; blockedStore.layout.rows = 2
        blockedStore.layout.order = Array(paths.prefix(12))
        blockedStore.apps = hideStore.apps; blockedStore.page = 1; blockedStore.selection = [paths[7]]
        try check(!blockedStore.hideApplications(blockedStore.selection) && blockedStore.error != nil &&
                  blockedStore.layout.hidden.isEmpty && blockedStore.page == 1 && blockedStore.selection == [paths[7]],
                  "隐藏写盘失败不得修改布局、跳页或丢失选择")

        // Settings changes preserve the current page and persist the layout.
        hideStore.layout = Layout()
        hideStore.layout.columns = 3; hideStore.layout.rows = 2
        hideStore.layout.order = paths
        hideStore.apps = Dictionary(uniqueKeysWithValues: paths.map { ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0)) })
        hideStore.error = nil; hideStore.page = 2
        var settingPageChanges = 0
        let settingPageObservation = hideStore.$page.dropFirst().sink { _ in settingPageChanges += 1 }
        SettingsView(store: hideStore).binding(\.hideNames).wrappedValue = true
        try check(hideStore.layout.hideNames && hideStore.page == 2 && settingPageChanges == 0,
                  "设置变更应保留当前页")
        let settingsPersisted = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: hideURL))
        try check(settingsPersisted.hideNames && settingsPersisted.order == paths && settingsPersisted.columns == 3,
                  "设置变更应完整持久化")
        settingPageObservation.cancel()

        // Dragging is silently ignored while searching, in settings, or while reorganizing.
        let dragStore = Store(stateURL: hideDirectory.appendingPathComponent("drag-silent.json"))
        dragStore.layout.columns = 3; dragStore.layout.rows = 2; dragStore.layout.sort = "custom"
        dragStore.layout.order = Array(paths.prefix(6))
        dragStore.apps = Dictionary(uniqueKeysWithValues: paths.prefix(6).map {
            ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0))
        })
        dragStore.query = "Fixture"
        let dragLayout = dragStore.layout
        try check(!dragStore.beginDrag(paths[0]) && dragStore.error == nil && dragStore.dragging.isEmpty &&
                  dragStore.query == "Fixture" && dragStore.layout == dragLayout,
                  "搜索期间拖动应静默忽略且不弹出错误")
        dragStore.query = ""; dragStore.settings = true
        try check(!dragStore.beginDrag(paths[0]) && dragStore.error == nil && dragStore.dragging.isEmpty &&
                  dragStore.layout == dragLayout, "设置期间拖动应静默忽略且不弹出错误")
        dragStore.settings = false; dragStore.reorganizing = true
        try check(!dragStore.beginDrag(paths[0]) && dragStore.error == nil && dragStore.dragging.isEmpty &&
                  dragStore.layout == dragLayout, "整理期间拖动应静默忽略且不弹出错误")
        dragStore.reorganizing = false
        try check(dragStore.beginDrag(paths[0]) && dragStore.dragging == [paths[0]] && dragStore.error == nil,
                  "正常状态下仍可开始拖动")
        dragStore.cancelDrag()

        print("PASS: return policies, legacy migration, timed/page/folder/search restoration, keyboard grid/search/short-page/scroll navigation, hide-in-place and boundaries")
    }
}
