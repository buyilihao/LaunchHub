import AppKit
import Combine
import SwiftUI

extension GridInteractionChecks {
    @MainActor static func folderLifecycle(paths: [String], apps: [String: Application]) throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let url = directory.appendingPathComponent("folder-lifecycle.json")
        let store = Store(stateURL: url)
        let folder = Folder(id: "lifecycle", name: "分组", apps: [paths[6], paths[7]])
        var original = Layout(); original.columns = 3; original.rows = 2; original.sort = "custom"
        original.order = Array(paths.prefix(6)) + [folder.id] + Array(paths.suffix(4))
        original.pageStarts = [folder.id]; original.folders = [folder]
        store.apps = apps; store.layout = original; store.page = 1
        store.dissolveGroup(folder.id)
        try check(store.page == 1 && store.layout.folders.isEmpty && store.currentItems.first == paths[6], "第二页解散应在原位置展开成员并停留第二页")
        try check(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)) == store.layout, "解散结果必须持久化")
        store.layout = original; store.page = 1; store.activate(folder.id)
        store.dissolveGroup(folder.id)
        try check(store.openFolder == nil && store.page == 1, "已展开分组解散后返回原主页面")
        store.layout = original; store.page = 1; store.activate(folder.id)
        store.removedApplication(paths[6]); store.removedApplication(paths[7])
        try check(store.layout.folders.isEmpty && store.openFolder == nil && store.page == 1, "最后成员卸载后清理空组并返回仍存在的原页")
        store.apps = apps; store.layout = original; store.page = 1; store.activate(folder.id)
        store.selection = Set(folder.apps); _ = store.beginDrag(paths[6]); store.dropIntent = .after(folder.id, nil)
        store.finishDrop()
        try check(store.layout.folders.isEmpty && store.openFolder == nil && store.page == 1, "整组拖出提交后自动清理来源并保持根页")
        var lastPage = original; lastPage.order = Array(paths.prefix(6)) + [folder.id]
        store.layout = lastPage; store.page = 1; store.activate(folder.id)
        store.change(preservingPage: true) { $0.removeFromLayout(Set(folder.apps)) }
        try check(store.page == 0 && store.openFolder == nil, "原末页随空组删除后仅夹取到实际剩余页")
        let blockedURL = directory.appendingPathComponent("folder-blocked")
        try Data("occupied".utf8).write(to: blockedURL)
        let blocked = Store(stateURL: blockedURL.appendingPathComponent("layout.json"))
        blocked.apps = apps; blocked.layout = original; blocked.page = 1; blocked.activate(folder.id)
        blocked.dissolveGroup(folder.id)
        try check(blocked.error != nil && blocked.layout == original && blocked.openFolder == folder.id && blocked.page == 0, "写盘失败不能解散或跳离当前展开分组")
        print("PASS: empty-folder cleanup, dissolve on current page, root return, last-page clamping, persistence and failure isolation")
    }
}
