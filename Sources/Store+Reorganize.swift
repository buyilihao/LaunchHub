// Store 布局整理与备份恢复扩展：协调页面一键整理、单步撤销以及备份导入导出。

import AppKit

extension Store {
    /// 打开整理弹窗前快照当前可见列表与页码，避免弹窗期间页面基准漂移。
    func beginReorganize() {
        arrangementDisplayed = visible
        arrangementPage = min(page, max(0, displayedPages.count - 1))
        reorganizing = true
    }

    /// 执行布局整理：校验可写性与列表未变，按需收集元数据，先写入整理前备份再落盘并记录撤销状态。
    func reorganize(_ options: ArrangeOptions, displayed: [String]) throws {
        guard repository.canSave else { throw LayoutError.invalid("布局文件读取失败，不能整理或覆盖备份。") }
        guard query.isEmpty, openFolder == nil, displayed == visible else { throw LayoutError.invalid("应用列表已经变化，请重新打开整理布局。") }
        let folders = Dictionary(uniqueKeysWithValues: layout.folders.map { ($0.id, $0) })
        arrangementColors.retain(Set(apps.keys).union(folders.keys))
        let candidate = try layout.reorganized(options: options, displayed: displayed) { ids in
            var metadata: [String: ArrangeMetadata] = [:]
            for id in ids {
                if let app = self.apps[id] {
                    metadata[id] = ArrangeMetadata(
                        name: self.name(id),
                        isApple: options.apple == .mixed ? nil : app.isSystemApplication,
                        added: app.added,
                        used: self.layout.lastOpened[id],
                        color: options.sort == .color ? try self.arrangementColors.value(for: id, image: app.icon, modified: app.iconModified, revision: app.iconRevision) : nil)
                } else if let folder = folders[id] {
                    metadata[id] = ArrangeMetadata(
                        name: folder.name,
                        isApple: false,
                        added: nil,
                        used: nil,
                        color: options.sort == .color ? try self.arrangementColors.value(for: id, image: self.folderIcon(id), modified: nil) : nil)
                }
            }
            return metadata
        }
        guard candidate != layout else { return }
        try repository.backupBeforeReorganize(layout)
        try persist(candidate)
        arrangementUndo = layout; arrangementAfter = candidate; arrangementUndoAvailable = true
        layout = candidate; selection = []; page = min(page, max(0, displayedPages.count - 1))
    }

    /// 单步撤销最近一次整理，仅在布局结构未被后续手工修改时生效。
    func undoReorganize() {
        guard let previous = arrangementUndo, let after = arrangementAfter else { return }
        // 避免覆盖后续手动编辑；仅变更使用时间戳或未改动布局的重新扫描不受影响。
        guard layout.order == after.order, layout.folders == after.folders, layout.hidden == after.hidden, layout.pageStarts == after.pageStarts else {
            error = "布局已发生其他更改，请通过备份恢复。"; return
        }
        var restored = layout
        restored.order = previous.order
        restored.pageStarts = previous.pageStarts
        restored.folders = previous.folders
        restored.sort = previous.sort
        restored.descending = previous.descending
        do {
            try persist(restored)
            layout = restored
            arrangementUndoAvailable = false
            arrangementUndo = nil
            arrangementAfter = nil
        } catch { self.error = "撤销整理失败：\(error.localizedDescription)" }
    }

    func exportBackup() { LauncherDialogs.exportBackup(store: self) }
    func importBackup() { LauncherDialogs.importBackup(store: self) }
    func importLegacyLaunchpad() { LauncherDialogs.importLegacyLaunchpad(store: self) }
    func dialogHost() throws -> NSWindow { try LauncherDialogs.dialogHost(window: dialogWindow) }

    /// 先将当前磁盘文件备份为导入前快照，再执行备份导入。
    func importBackupPreservingCurrent(_ backup: Layout) throws {
        try repository.backupBeforeImport()
        try commitImport(backup)
    }

    /// 过滤备份中的缺失应用并以 recovering 模式落盘，同时重置界面状态并触发重新扫描。
    func commitImport(_ backup: Layout) throws {
        let imported = try LayoutBackup.preparedForImport(backup)
        try persist(imported, recovering: true)
        cancelAppearancePreviews()
        returnToHome()
        layout = imported; arrangementUndoAvailable = false
        scan(); onAppearanceChanged?()
    }
}
