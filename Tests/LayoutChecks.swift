import Foundation
@main struct LayoutChecks {
    static func main() throws {
        var layout = Layout()
        let a = "/Applications/A.app", b = "/Applications/B.app", c = "/Applications/C.app"
        layout.reconcile([a, b, c]); layout.reconcile([a, b, c])
        precondition(layout.order == [a, b, c], "扫描不应重复添加应用")
        layout.group([a, b], name: "工作")
        let folder = layout.folders[0].id
        precondition(layout.order == [folder, c] && layout.folders[0].apps == [a, b])
        layout.move([c], before: nil, into: folder)
        precondition(layout.order == [folder] && layout.folders[0].apps == [a, b, c])
        layout.move([b], before: folder)
        precondition(layout.order == [b, folder] && layout.folders[0].apps == [a, c])
        layout.ungroup(folder)
        precondition(layout.order == [b, a, c] && layout.folders.isEmpty)
        do {
        var grouped = Layout()
        let source = Folder(id: "source", name: "来源", apps: [a, b])
        let destination = Folder(id: "destination", name: "目标", apps: [c])
        grouped.order = [source.id, destination.id]; grouped.pageStarts = [destination.id]
        grouped.folders = [source, destination]
        let moved = try grouped.applyingDrop([a, b], intent: .folder(destination.id))
        precondition(moved.order == [destination.id] && moved.folders.count == 1 && moved.folders[0].apps == [c, a, b] && moved.pageStarts == [])
        let extracted = try grouped.applyingDrop([a, b], intent: .after(source.id, nil))
        precondition(extracted.order == [a, b, destination.id] && extracted.folders == [destination], "整组拖出后删除空来源，但保留原位置落点")
        let reordered = try grouped.applyingDrop([b, a], intent: .append(source.id))
        precondition(reordered.folders.first?.id == source.id && reordered.folders.first?.apps == [b, a], "整组内部重排时临时为空不能删除容器")
        var sameFolder = grouped; sameFolder.move([b, a], before: nil, into: source.id)
        precondition(sameFolder.folders.first?.apps == [b, a])
        var removed = grouped; removed.removeFromLayout([a, b])
        precondition(removed.order == [destination.id] && removed.folders == [destination] && removed.pageStarts == [])
        let empty = Folder(id: "empty", name: "空组", apps: [])
        var legacy = grouped; legacy.order = [empty.id, source.id, destination.id]; legacy.folders.insert(empty, at: 0)
        legacy.pageStarts = [source.id, destination.id]
        legacy.hidden = [a, b]; legacy.reconcile([c])
        precondition(legacy.folders == grouped.folders && legacy.order == grouped.order && legacy.pageStarts == [destination.id], "清理旧空组，但保留有隐藏或离线成员的分组")
        _ = try legacy.validated()
        }
        var hiding = Layout()
        let hideTop = "/Applications/HideTop.app", hideTail = "/Applications/HideTail.app"
        hiding.order = [hideTop, folder, hideTail]
        hiding.pageStarts = [folder]
        hiding.folders = [Folder(id: folder, name: "工作", apps: [a, b, c], pageStarts: [c])]
        hiding.hide([b])
        precondition(hiding.hidden == [b] && hiding.order == [hideTop, folder, hideTail, b] &&
                     hiding.folders[0].apps == [a, c] && hiding.folders[0].pageStarts == [c],
                     "隐藏文件夹成员应移出文件夹并保留顶层折叠位置")
        hiding.hide([a, c])
        precondition(hiding.folders.isEmpty && !hiding.order.contains(folder) && hiding.order == [hideTop, hideTail, b, a, c] &&
                     hiding.pageStarts == [hideTail],
                     "隐藏文件夹最后成员后应删除空壳文件夹并修正顶层分页边界")
        _ = try hiding.validated()
        var shell = Layout()
        let shellFolder = "shell-folder"
        shell.order = [hideTop, shellFolder]
        shell.folders = [Folder(id: shellFolder, name: "空壳", apps: [a], pageStarts: nil)]
        shell.hide([a])
        precondition(shell.folders.isEmpty && shell.order == [hideTop, a] && shell.hidden == [a] && !shell.order.contains(shellFolder),
                     "隐藏唯一成员后不得残留空壳文件夹")
        _ = try shell.validated()
        layout.hidden.insert(a)
        let restored = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)).validated()
        precondition(restored == layout, "备份应完整保留布局")
        var corrupt = layout; corrupt.order.append(a)
        do { _ = try corrupt.validated(); fatalError("应拒绝重复应用") } catch LayoutError.invalid { }
        corrupt = layout; corrupt.columns = 0
        do { _ = try corrupt.validated(); fatalError("应拒绝非法网格") } catch LayoutError.invalid { }
        corrupt = layout; corrupt.version = 9
        do { _ = try corrupt.validated(); fatalError("应拒绝未知版本") } catch LayoutError.invalid { }
        layout.reconcile([b]); precondition(layout.order.contains(a), "暂时离线的应用应保留位置")
        var renamed = layout
        try renamed.renameApplication(a, to: "工作台", originalName: "A")
        precondition(renamed.aliases[a] == "工作台" && renamed.order == layout.order)
        let aliasBackup = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(renamed)).validated()
        precondition(aliasBackup == renamed, "备份应保留自定义名称")
        try renamed.renameApplication(a, to: "  ", originalName: "A")
        precondition(renamed == layout, "清空名称应恢复原名")
        try renamed.renameApplication(a, to: "工作台", originalName: "A")
        try renamed.renameApplication(a, to: "A", originalName: "A")
        precondition(renamed == layout)
        do { try renamed.renameApplication("/unknown.app", to: "未知", originalName: "Unknown"); fatalError("不能重命名未知应用") } catch LayoutError.invalid { }
        renamed.aliases[a] = "   "
        do { _ = try renamed.validated(); fatalError("拒绝损坏的名称") } catch LayoutError.invalid { }
        var preAliasSchema = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layout)) as! [String: Any]
        preAliasSchema.removeValue(forKey: "aliases"); preAliasSchema.removeValue(forKey: "hideDock")
        let preAliasLayout = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: preAliasSchema)).validated()
        precondition(preAliasLayout == layout, "旧布局没有自定义名称与隐藏程序坞字段仍可加载")
        var drop = Layout(); drop.order = [a, b, c]
        drop = try drop.applyingDrop([a], intent: .group(c))
        let grouped = drop.folders[0]
        precondition(drop.order == [b, grouped.id] && grouped.apps == [c, a], "拖到应用中心应在目标位置新建文件夹")
        drop = try drop.applyingDrop([b], intent: .folder(grouped.id))
        precondition(drop.folders[0].apps == [c, a, b])
        drop = try drop.applyingDrop([b], intent: .before(c, grouped.id))
        precondition(drop.folders[0].apps == [b, c, a], "文件夹内调整顺序不能移动到根目录")
        drop = try drop.applyingDrop([c, a], intent: .after(grouped.id, nil))
        precondition(drop.order == [grouped.id, c, a] && drop.folders[0].apps == [b])
        let stable = drop
        for invalid in [DropIntent.folder(grouped.id), .group(a)] {
            do { _ = try drop.applyingDrop([grouped.id], intent: invalid); fatalError("不允许嵌套文件夹") } catch LayoutError.invalid { }
        }
        do { _ = try drop.applyingDrop([a], intent: .before(b, nil)); fatalError("不允许跨容器错误落点") } catch LayoutError.invalid { }
        do { _ = try drop.applyingDrop([a, a], intent: .before(c, nil)); fatalError("不允许重复拖动项目") } catch LayoutError.invalid { }
        do { _ = try drop.applyingDrop(["/missing.app"], intent: .append(nil)); fatalError("不允许未知拖动项目") } catch LayoutError.invalid { }
        precondition(drop == stable, "失败的移动不能改变原布局")
        drop.hidden.insert(a)
        do { _ = try drop.applyingDrop([a], intent: .group(c)); fatalError("隐藏应用不能合并") } catch LayoutError.invalid { }
        var paged = Layout(); let paths = (0..<80).map { "/Applications/App\($0).app" }; paged.order = paths
        paged = try paged.applyingDrop(Array(paths[0..<3]), intent: .before(paths[35], nil))
        precondition(Array(paged.order[32..<36]) == [paths[0], paths[1], paths[2], paths[35]], "跨页插入应保持目标前的位置及批量顺序")
        precondition(Set(paged.order) == Set(paths) && paged.order.count == paths.count, "跨页移动不能丢失或重复应用")
        for moving in [Array(paths[0..<3]), Array(paths[40..<43]), [paths[0], paths[40], paths[79]]] {
            var start = Layout(); start.order = paths
            let intent = DropIntent.pageStart(1, size: 35, displayed: paths, moving: moving, folder: nil)
            let result = try start.applyingDrop(moving, intent: intent)
            precondition(Array(result.order[35..<(35 + moving.count)]) == moving, "释放到页边缘应位于目标页，先移除来源再计算边界")
            precondition(result.order.filter { !moving.contains($0) } == paths.filter { !moving.contains($0) })
        }
        var shortPages = Layout(); shortPages.order = [a,b,c]; shortPages.pageStarts = [c]
        precondition(shortPages.displayPages([a,b,c]) == [[a,b],[c]])
        shortPages = try shortPages.applyingDrop([a], intent: shortPages.pageDrop(1, visible: [a,b,c], moving: [a], folder: nil))
        precondition(shortPages.displayPages(shortPages.order) == [[b],[a,c]], "导入短页面中的跨页移动必须保持原边界")
        shortPages = try shortPages.applyingDrop([a], intent: .group(c))
        precondition(shortPages.displayPages(shortPages.order).map(\.count) == [1,1])
        shortPages.ungroup(shortPages.folders[0].id)
        _ = try shortPages.validated()
        precondition(shortPages.displayPages(shortPages.order) == [[b],[c,a]])
        var wholePage = Layout(); wholePage.order = [a,b,c]; wholePage.pageStarts = [c]
        wholePage.group([a,b], name: "Page one")
        precondition(wholePage.displayPages(wholePage.order).map(\.count) == [1,1], "分组整个第一页不能吞掉第二页边界")
        var oldSchema = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layout)) as! [String: Any]
        oldSchema["version"] = 1
        oldSchema.removeValue(forKey: "customShortcut"); oldSchema.removeValue(forKey: "showMenuBarIcon"); oldSchema.removeValue(forKey: "showDockIcon"); oldSchema.removeValue(forKey: "hideDock")
        let migrated = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: oldSchema)).validated()
        var expectedMigration = layout; expectedMigration.showDockIcon = true
        expectedMigration.hidden.insert("/System/Applications/Apps.app")
        precondition(migrated == expectedMigration && migrated.version == 4 && migrated.hideDock && migrated.sort == "name" && migrated.background == "wallpaper", "v1迁移应完整保留布局、默认隐藏系统 Apps 并规范为默认排序与系统壁纸")
        oldSchema["dimming"] = 0.7
        let narrowed = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: oldSchema)).validated()
        precondition(narrowed.dimming == 0.5, "超出新上限的背景深度应收敛到上限而不是判定为无效")
        oldSchema["dimming"] = layout.dimming
        var v3Schema = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layout)) as! [String: Any]
        v3Schema["version"] = 3; v3Schema["hidden"] = []
        let migratedV3 = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: v3Schema)).validated()
        precondition(migratedV3.version == 4 && migratedV3.hidden.contains("/System/Applications/Apps.app"), "v3升级默认隐藏系统 Apps")
        var unhiddenV4 = migratedV3; unhiddenV4.hidden.remove("/System/Applications/Apps.app")
        let preservedUnhidden = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(unhiddenV4)).validated()
        precondition(!preservedUnhidden.hidden.contains("/System/Applications/Apps.app"), "v4保留用户取消隐藏系统 Apps 的选择")
        oldSchema["version"] = 2
        do { _ = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: oldSchema)); fatalError("v2缺失必需字段不得静默补齐") } catch DecodingError.keyNotFound { }
        var withShortcut = layout
        withShortcut.shortcut = "custom"
        withShortcut.customShortcut = KeyShortcut(keyCode: 40, modifiers: KeyShortcut.command | KeyShortcut.option, label: "K")
        withShortcut.showDockIcon = false; withShortcut.showMenuBarIcon = false
        let shortcutRoundTrip = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(withShortcut)).validated()
        precondition(shortcutRoundTrip == withShortcut && shortcutRoundTrip.resolvedShortcut?.display == "⌥⌘K")
        for invalid in [KeyShortcut(keyCode: 40, modifiers: 0, label: "K"), KeyShortcut(keyCode: 40, modifiers: KeyShortcut.shift, label: "K"), KeyShortcut(keyCode: 1000, modifiers: KeyShortcut.command, label: "K"), KeyShortcut(keyCode: 40, modifiers: 1, label: "K")] {
            do { _ = try invalid.validated(); fatalError("无效快捷键应被拒绝") } catch LayoutError.invalid { }
        }
        _ = try KeyShortcut(keyCode: 118, modifiers: 0, label: "F4").validated()
        withShortcut.customShortcut = nil
        do { _ = try withShortcut.validated(); fatalError("custom模式需要具体键位") } catch LayoutError.invalid { }
        print("PASS: reconcile, grouping, movement, ungroup, hidden folder members and shell cleanup, backup round-trip, invalid structure/settings/version, unavailable source preservation, drag grouping, folder reorder, cross-page batch placement, rejected invalid drops, v1 migration, dimming range narrowing, strict v2 decoding, custom shortcut persistence/validation")
    }
}
