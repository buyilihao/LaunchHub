// 应用级系统操作封装：添加到 Dock、调用访达“显示简介”及二次确认强制退出。
// 作为菜单动作与 DockIntegration / FinderIntegration 之间的主线程协调层。

import AppKit

/// 主线程系统动作集合，统一处理操作反馈、模态确认与启动台窗口收起时机。
@MainActor enum LauncherActions {
    static func isInDock(_ url: URL) -> Bool {
        guard let entries = try? DockIntegration.readApplications() else { return false }
        return (try? DockIntegration.contains(url, in: entries)) ?? false
    }
    @discardableResult static func addToDock(_ id: String, store: Store) -> Bool {
        guard let app = store.apps[id] else { return false }
        return addToDock(URL(fileURLWithPath: id), name: app.name, store: store)
    }
    @discardableResult static func addToDock(_ url: URL, name: String, store: Store, dismissOnAdd: Bool = true) -> Bool {
        do {
            let result = try DockIntegration.add(url, name: name,
                backupURL: store.stateURL.deletingLastPathComponent().appendingPathComponent("dock.before-add.plist"))
            switch result {
            case .added:
                if dismissOnAdd { store.dismiss?() }
                return true
            case .alreadyPresent:
                return true
            }
        } catch { store.error = error.localizedDescription; return false }
    }
    static func showInfo(_ id: String, store: Store) {
        guard !store.showingInformation else { return }
        store.showingInformation = true
        let launcherWindow = NSApp.keyWindow
        // 浮动全屏窗口不能遮挡系统的权限确认对话框，调用访达前需先收起启动台。
        store.dismiss?()
        Task { @MainActor in
            defer { store.showingInformation = false }
            do { try await FinderIntegration.showInformation(for: URL(fileURLWithPath: id)) }
            catch {
                launcherWindow?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                store.error = error.localizedDescription
            }
        }
    }
    static func forceQuit(_ application: NSRunningApplication, id: String, store: Store) {
        let alert = NSAlert()
        alert.messageText = "强制退出“\(store.name(id))”？"
        alert.informativeText = "未保存的更改可能丢失。"
        alert.addButton(withTitle: "强制退出"); alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn, !application.forceTerminate() {
            store.error = "强制退出失败。"
        }
    }
}
