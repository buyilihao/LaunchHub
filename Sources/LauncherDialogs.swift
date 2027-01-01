// 启动台模态文件与确认面板管理：处理布局备份导入/导出及自定义应用来源目录选择。
// 通过定位最深层 attachedSheet 作为宿主窗口，确保对话框正确展示在置顶启动台之上。

import AppKit
import UniformTypeIdentifiers

/// 封装 NSSavePanel、NSOpenPanel 与 NSAlert 的 sheet 展示逻辑。
@MainActor enum LauncherDialogs {
    static func exportBackup(store: Store) {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "LaunchHub.json"; panel.allowedContentTypes = [.json]
        do {
            let host = try store.dialogHost()
            panel.beginSheetModal(for: host) { [weak store] response in
                guard let store, response == .OK, let url = panel.url else { return }
                do { try JSONEncoder().encode(store.layout.validated()).write(to: url, options: .atomic) }
                catch { store.error = "导出失败：\(error.localizedDescription)" }
            }
        } catch { store.error = "导出失败：\(error.localizedDescription)" }
    }
    static func importBackup(store: Store) {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
        do {
            let host = try store.dialogHost()
            panel.beginSheetModal(for: host) { [weak store] response in
                guard let store, response == .OK, let url = panel.url else { return }
                confirmImport(from: url, host: host, store: store)
            }
        } catch { store.error = "导入失败：\(error.localizedDescription)" }
    }
    private static func confirmImport(from url: URL, host: NSWindow, store: Store) {
        do {
            let imported = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)).validated()
            let alert = NSAlert(); alert.messageText = "替换当前布局？"; alert.informativeText = "将恢复备份中的排序和文件夹，自动跳过本机未安装的应用。现有布局将保存为 layout.before-import.json。"; alert.addButton(withTitle: "替换"); alert.addButton(withTitle: "取消")
            alert.beginSheetModal(for: host) { [weak store] response in
                guard let store, response == .alertFirstButtonReturn else { return }
                do {
                    try store.importBackupPreservingCurrent(imported)
                } catch { store.error = "导入失败：\(error.localizedDescription)" }
            }
        } catch { store.error = "导入失败：\(error.localizedDescription)" }
    }
    static func importLegacyLaunchpad(store: Store) {
        do {
            let host = try store.dialogHost()
            if let loaded = LegacyLaunchpad.loadDefault() {
                confirmLegacyImport(snapshot: loaded.snapshot, host: host, store: store)
            } else {
                chooseLegacyDatabase(host: host, store: store)
            }
        } catch { store.error = "导入失败：\(error.localizedDescription)" }
    }
    private static func chooseLegacyDatabase(host: NSWindow, store: Store) {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
        panel.message = "选择旧版启动台数据库文件（com.apple.dock.launchpad/db/db）"
        panel.beginSheetModal(for: host) { [weak store] response in
            guard let store, response == .OK, let url = panel.url else { return }
            do {
                let snapshot = try LegacyLaunchpad.load(from: url)
                confirmLegacyImport(snapshot: snapshot, host: host, store: store)
            } catch { store.error = "导入失败：\(error.localizedDescription)" }
        }
    }
    private static func confirmLegacyImport(snapshot: LegacyLaunchpadSnapshot, host: NSWindow, store: Store) {
        do {
            let resolver = LegacyLaunchpadAppResolver(apps: store.apps)
            let result = try LegacyLaunchpad.convert(snapshot, base: store.layout, resolve: resolver.resolve)
            var details = ["将还原 \(result.applicationCount) 个应用、\(result.folderCount) 个文件夹，共 \(result.pageCount) 页，并切换为自定义排序。"]
            if !result.skippedTitles.isEmpty {
                details.append("有 \(result.skippedTitles.count) 个应用未在本机找到，将自动跳过。")
            }
            details.append("本机其余已安装应用会追加到布局末尾。现有布局将保存为 layout.before-import.json，外观及其他设置保持不变。")
            let alert = NSAlert(); alert.messageText = "导入旧版启动台布局？"; alert.informativeText = details.joined()
            alert.addButton(withTitle: "导入"); alert.addButton(withTitle: "取消")
            alert.beginSheetModal(for: host) { [weak store] response in
                guard let store, response == .alertFirstButtonReturn else { return }
                do {
                    try store.importBackupPreservingCurrent(result.layout)
                } catch { store.error = "导入失败：\(error.localizedDescription)" }
            }
        } catch { store.error = "导入失败：\(error.localizedDescription)" }
    }
    static func dialogHost(window: NSWindow?) throws -> NSWindow {
        guard var host = window, host.isVisible else { throw LayoutError.invalid("启动台窗口不可用，无法显示对话框。") }
        // 设置、布局整理与卸载预览本身已是 sheet；需挂载到最深层 sheet 上以保持在置顶启动台窗口之上。
        while let sheet = host.attachedSheet { host = sheet }
        return host
    }
    static func addSource(store: Store) {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        do {
            panel.beginSheetModal(for: try store.dialogHost()) { [weak store] response in
                guard let store, response == .OK, let url = panel.url, !store.layout.sources.contains(url.path) else { return }
                store.change(preservingPage: true) { $0.sources.append(url.path) }; store.scan()
            }
        } catch { store.error = "添加来源失败：\(error.localizedDescription)" }
    }
}
