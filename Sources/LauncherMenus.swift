// 启动台全局主菜单与图块上下文菜单：汇总排序、视图切换、布局备份及单个应用/文件夹操作。
// 菜单项仅将用户指令转发给 Store 与 LauncherActions，不持有独立业务状态。

import SwiftUI
import AppKit

/// 启动台全局主菜单（挂载于搜索栏“更多”按钮及背景右键菜单）。
struct LauncherMainMenu: View {
    @ObservedObject var store: Store
    var body: some View {
        Button("设置…") { store.settings = true }
        Menu("排序方式") {
            ForEach([("custom", "自定义"), ("name", "名称"), ("added", "添加日期"), ("used", "上次使用")], id: \.0) { value, title in
                Button((store.layout.sort == value ? "✓ " : "") + title) { store.change { $0.sort = value } }
            }
            Divider(); Toggle("倒序", isOn: Binding(get: { store.layout.descending }, set: { value in store.change { $0.descending = value } }))
        }
        Button(store.layout.fullscreen ? "切换到窗口" : "切换到全屏") { store.change { $0.fullscreen.toggle() }; store.onAppearanceChanged?() }
        Button(store.layout.scrolling ? "分页浏览" : "滚动浏览") { store.change { $0.scrolling.toggle() } }
        Divider()
        Button("整理布局…") { store.beginReorganize() }.disabled(!store.query.isEmpty || store.openFolder != nil)
        if store.arrangementUndoAvailable { Button("撤销上次整理") { store.undoReorganize() } }
        Button("刷新应用") { store.scan() }
        Button("导出布局…") { store.exportBackup() }
        Button("导入布局…") { store.importBackup() }
        Divider()
        Button("将 Back2Launch 添加到程序坞") { LauncherActions.addToDock(Bundle.main.bundleURL, name: "Back2Launch", store: store) }
        Button("关闭启动台") { store.dismiss?() }
        Button("退出 Back2Launch") { NSApp.terminate(nil) }
    }
}

/// 单个应用或文件夹图块的右键上下文菜单，依据运行状态、自定义别名与文件夹列表动态展示。
struct LauncherTileMenu: View {
    let store: Store
    let state: TileRenderState
    private var id: String { state.id }
    let onRename: () -> Void
    var body: some View {
        Button("打开") { store.activate(id) }
        if state.app != nil {
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: id)]); store.dismiss?() }
            Button("显示简介") { LauncherActions.showInfo(id, store: store) }.disabled(state.showingInformation)
            Button("添加到程序坞") { LauncherActions.addToDock(id, store: store) }
            Button("重命名") {
                onRename()
            }
            if state.hasAlias {
                Button("恢复原名") { store.renamingApp = id; store.finishApplicationRename(id, value: "") }
            }
            if let running = state.runningApplication {
                Button("退出应用") { if !running.terminate() { store.error = "应用未接受退出请求。" } }
                Button("强制退出…") {
                    LauncherActions.forceQuit(running, id: id, store: store)
                }
            }
            Divider()
            Button("选择") { store.selection.insert(id) }
            Button("新建文件夹") { store.selection.insert(id); store.groupSelection() }
            Menu("移动到") {
                Button("主页面") {
                    let leavingFolder = store.openFolder != nil
                    if store.change(preservingPage: true, { $0.move([id], before: nil) }), leavingFolder { store.closeFolder() }
                }
                ForEach(state.folders.folders) { folder in Button(folder.name) { store.change(preservingPage: true) { $0.move([id], before: nil, into: folder.id) } } }
            }
            Button("隐藏") { store.hideApplications([id]) }
            Divider()
            Button("卸载…", role: .destructive) { store.trash(id) }
        } else {
            Button("重命名") {
                onRename()
            }
            Button("解散分组") { store.dissolveGroup(id) }
        }
    }
}
