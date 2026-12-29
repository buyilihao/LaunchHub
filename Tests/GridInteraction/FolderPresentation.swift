import AppKit
import Combine
import SwiftUI

extension GridInteractionChecks {
    @MainActor static func folderPresentation(paths: [String], apps: [String: Application]) throws {
        let store = Store(stateURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("presentation.json"))
        store.apps = apps; store.layout.columns = 3; store.layout.rows = 2; store.layout.sort = "custom"
        var folder = Folder(name: "过渡", apps: Array(paths[6...11]))
        folder.pageStarts = [paths[9]]
        store.layout.folders = [folder]
        store.layout.order = Array(paths[0...5]) + [folder.id]
        store.page = 1
        let root = GridPresentation(store: store)
        store.activate(folder.id)
        let opening = GridPresentation(store: store)
        try check(root.currentItems == [folder.id] && root.page == 1 && root.folder == nil && root.pageCount == 2, "打开时退出中的主页面保留原图标、页码和圆点")
        try check(opening.currentItems == Array(paths[6...8]) && opening.folder == folder.id && opening.title == "过渡", "进入的文件夹只读取成员快照")
        store.page = 1; store.keyboardFocus = paths[10]
        let closing = GridPresentation(store: store)
        store.closeFolder()
        let returned = GridPresentation(store: store)
        try check(closing.currentItems == Array(paths[9...11]) && closing.page == 1 && closing.focused == paths[10], "收起中的文件夹不能换成根页面成员或重新计算行数")
        try check(returned.currentItems == root.currentItems && returned.page == root.page, "退出后主页面直接回到原页而非先显示第一页")
        store.activate(folder.id); store.query = "GridFixture"
        let searching = GridPresentation(store: store)
        try check(searching.folder == nil && searching.identity.folder == folder.id && searching.items.count == apps.count, "文件夹内搜索呈现搜索网格，同时保留真实交互上下文")
        store.query = ""; store.layout.scrolling = true
        let scrolling = GridPresentation(store: store)
        store.closeFolder()
        try check(scrolling.currentItems == folder.apps, "滚动模式的退出层也必须保留完整文件夹成员")
        print("PASS: independent root/folder content, page/focus snapshots, search presentation and scrolling transitions")
    }
}
