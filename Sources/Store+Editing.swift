// Store 编辑操作扩展：管理卸载模式、文件夹分组/解散、应用隐藏、重命名与扫描来源维护。
// 所有持久性变更均先完成落盘再发布，避免内存状态与磁盘布局脱节。

import AppKit

extension Store {
    /// 仅在主界面空闲（无设置、整理、弹窗、重命名、录键、报错或拖拽）时允许进入卸载模式。
    var canShowUninstallMode: Bool {
        !settings && !reorganizing && uninstallRequest == nil && !isRenaming &&
        !recordingShortcut && !showingInformation && error == nil && dragging.isEmpty
    }

    var uninstallMode: Bool {
        (longPressUninstall || (optionHeld && layout.optionUninstall)) && canShowUninstallMode
    }

    @discardableResult func beginLongPressUninstall() -> Bool {
        guard canShowUninstallMode else { return false }
        selection = []
        if !longPressUninstall { longPressUninstall = true }
        return true
    }

    func endUninstallMode() {
        if longPressUninstall { longPressUninstall = false }
        if optionHeld { optionHeld = false }
    }

    /// 仅在单独按住 Option 键时激活快捷卸载态，避免与其他组合快捷键冲突。
    func updateModifiers(_ flags: NSEvent.ModifierFlags) {
        let held = flags.intersection([.option, .command, .control, .shift]) == [.option]
        if optionHeld != held { optionHeld = held }
    }

    func dissolveGroup(_ id: String) {
        guard layout.folders.contains(where: { $0.id == id }) else { error = "分组已不存在"; return }
        change(preservingPage: true) { $0.ungroup(id) }
    }

    @discardableResult func hideApplications<S: Sequence>(_ ids: S) -> Bool where S.Element == String {
        let targets = Set(ids.filter { apps[$0] != nil })
        guard !targets.isEmpty else { selection = []; return false }
        return change(preservingPage: true) { $0.hidden.formUnion(targets) }
    }

    @discardableResult func unhideApplication(_ id: String) -> Bool {
        change(preservingPage: true) { $0.hidden.remove(id) }
    }

    /// 将当前多选中的应用按可见顺序打包为新文件夹。
    func groupSelection() {
        let ids = visible.filter { selection.contains($0) && apps[$0] != nil }
        guard !ids.isEmpty else { return }
        change { $0.group(ids, name: "新建文件夹") }
    }

    func rename(_ id: String) {
        if apps[id] != nil {
            cancelDrag()
            renamingApp = id
            return
        }
        guard layout.folders.contains(where: { $0.id == id }) else { error = "文件夹不存在"; return }
        cancelDrag(); renamingFolder = id
    }

    /// 提交或取消文件夹重命名；仅匹配当前处于重命名态的目标，防止延迟回调串台。
    func finishFolderRename(_ id: String, value: String?) {
        guard renamingFolder == id else { return }
        renamingFolder = nil
        guard let value else { return }
        do {
            let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw LayoutError.invalid("文件夹名称不能为空") }
            var candidate = layout
            guard let index = candidate.folders.firstIndex(where: { $0.id == id }) else { throw LayoutError.invalid("文件夹已不存在") }
            candidate.folders[index].name = name
            try persist(candidate); layout = candidate
        } catch { self.error = "保存文件夹名称失败：\(error.localizedDescription)" }
    }

    /// 提交或取消应用显示名覆盖；为空或与原名一致时自动移除别名记录。
    func finishApplicationRename(_ id: String, value: String?) {
        guard renamingApp == id else { return }
        renamingApp = nil
        guard let value, let app = apps[id] else { return }
        do {
            var candidate = layout
            try candidate.renameApplication(id, to: value, originalName: app.name)
            try persist(candidate)
            layout = candidate
        } catch { self.error = "保存应用名称失败：\(error.localizedDescription)" }
    }

    func setSourceEnabled(_ path: String, enabled: Bool) {
        guard layout.sources.contains(path) else { error = "应用来源已不存在：\(path)"; return }
        change(preservingPage: true) { if enabled { $0.disabledSources.remove(path) } else { $0.disabledSources.insert(path) } }
        scan()
    }

    func removeSource(_ path: String) {
        change(preservingPage: true) { $0.sources.removeAll { $0 == path }; $0.disabledSources.remove(path) }
        scan()
    }

    func addSource() { LauncherDialogs.addSource(store: self) }

    /// 系统应用不可卸载：已加载应用依据系统归属判断，未加载路径按系统应用目录兜底。
    func canUninstall(_ id: String) -> Bool {
        if let app = apps[id] { return !app.isSystemApplication }
        return !id.hasPrefix("/System/Applications/")
    }

    func trash(_ id: String) {
        guard canUninstall(id) else { return }
        uninstallRequest = UninstallRequest(id: id)
    }

    /// 应用被卸载后同步清理内存列表、布局占位、隐藏标记与自定义别名。
    func removedApplication(_ id: String) {
        apps.removeValue(forKey: id)
        change(preservingPage: true) { $0.removeFromLayout([id]); $0.hidden.remove(id); $0.aliases.removeValue(forKey: id) }
    }
}
