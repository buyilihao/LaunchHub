import AppKit
@main struct ReorganizeChecks {
    @MainActor static func main() throws {
        let ids = (0..<15).map { "/Applications/App\($0).app" }
        let date = Date(timeIntervalSince1970: 100)
        let metadata = Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
            (id, ArrangeMetadata(name: String(format: "%02d", 15 - index), isApple: index % 3 == 0, added: date.addingTimeInterval(Double(index)), used: nil, color: Double(index) / 20))
        })
        var layout = Layout(); layout.columns = 3; layout.rows = 2; layout.order = ids
        var options = ArrangeOptions(); options.pages = [0, 2]; options.sort = .name
        let separate = try layout.reorganized(options: options, displayed: ids, metadata: metadata)
        precondition(separate.order == Array(ids[0..<6].reversed()) + Array(ids[6..<12]) + Array(ids[12..<15].reversed()), "逐页整理不能跨页移动或改变未选页面")
        var requested = Set<String>()
        let scoped = try layout.reorganized(options: options, displayed: ids) { needed in
            requested = needed
            return metadata.filter { needed.contains($0.key) }
        }
        precondition(scoped == separate && requested == Set(Array(ids[0..<6]) + Array(ids[12..<15])), "只准备选中页面的元数据且排序结果不变")
        options.acrossPages = true
        let combined = try layout.reorganized(options: options, displayed: ids, metadata: metadata)
        precondition(combined.order == [ids[14], ids[13], ids[12], ids[5], ids[4], ids[3]] + Array(ids[6..<12]) + [ids[2], ids[1], ids[0]], "跨页只合并选中页面，并保留未选页面")
        options.pages = []; do { _ = try layout.reorganized(options: options, displayed: ids, metadata: metadata); fatalError("空范围必须拒绝") } catch LayoutError.invalid { }
        options.pages = [3]; do { _ = try layout.reorganized(options: options, displayed: ids, metadata: metadata); fatalError("越界页面必须拒绝") } catch LayoutError.invalid { }
        options.pages = [0]; options.acrossPages = false; options.apple = .first
        let apple = try layout.reorganized(options: options, displayed: ids, metadata: metadata)
        precondition(Array(apple.order.prefix(2)) == [ids[3], ids[0]], "Apple 应用前置应优先于名称")
        options.apple = .mixed; options.sort = .used; options.descending = true
        let unknownDates = try layout.reorganized(options: options, displayed: ids, metadata: metadata)
        precondition(unknownDates.order == ids, "未知日期必须稳定，不得伪造时间或反转同值顺序")
        layout.hidden = [ids[1]]
        options.sort = .name; options.descending = false
        let visible = ids.filter { !layout.hidden.contains($0) }
        let hidden = try layout.reorganized(options: options, displayed: visible, metadata: metadata)
        precondition(hidden.order[1] == ids[1] && hidden.hidden == layout.hidden, "隐藏应用的存储位置和状态必须保留")
        var grouped = Layout(); grouped.columns = 3; grouped.rows = 2
        let missing = "/Unavailable/Offline.app", hiddenChild = "/Applications/Hidden.app"
        let folder = Folder(name: "工作", apps: [ids[1], ids[2], hiddenChild, missing])
        let unselected = Folder(name: "保持", apps: [ids[12]])
        grouped.order = [ids[0], folder.id] + Array(ids[3..<7]) + [unselected.id] + Array(ids[7..<12])
        grouped.folders = [folder, unselected]; grouped.hidden = [hiddenChild]
        var groupMetadata = metadata
        groupMetadata[folder.id] = ArrangeMetadata(name: folder.name, isApple: false, added: nil, used: nil, color: 0.5)
        groupMetadata[unselected.id] = ArrangeMetadata(name: unselected.name, isApple: false, added: nil, used: nil, color: 0.5)
        options = ArrangeOptions(); options.pages = [0]; options.ungroup = true
        let ungrouped = try grouped.reorganized(options: options, displayed: grouped.order, metadata: groupMetadata)
        let scopedUngrouped = try grouped.reorganized(options: options, displayed: grouped.order) { needed in
            requested = needed
            return groupMetadata.filter { needed.contains($0.key) }
        }
        precondition(scopedUngrouped == ungrouped && !requested.contains(folder.id) && !requested.contains(unselected.id) && !requested.contains(hiddenChild) && requested.contains(missing), "解散仅请求所选页及可见子项，保留离线成员语义")
        precondition(ungrouped.folders == [unselected], "仅解散选中页的文件夹")
        precondition(Array(ungrouped.order.prefix(7)) == [ids[0], ids[3], ids[4], ids[5], ids[6], ids[1], ids[2]], "解散的成员应加到原页末尾，再延伸后页")
        precondition(ungrouped.order.contains(hiddenChild) && ungrouped.order.contains(missing), "隐藏与离线的文件夹成员不能丢失")
        let beforeApps = Set(grouped.order.filter { !grouped.folders.map(\.id).contains($0) } + grouped.folders.flatMap(\.apps))
        let afterApps = Set(ungrouped.order.filter { !ungrouped.folders.map(\.id).contains($0) } + ungrouped.folders.flatMap(\.apps))
        precondition(beforeApps == afterApps)
        options.ungroup = false; options.sort = .name; options.folders = .first
        let folderSorted = try grouped.reorganized(options: options, displayed: grouped.order, metadata: groupMetadata)
        precondition(folderSorted.order.first == folder.id && folderSorted.folders[1] == unselected)
        precondition(folderSorted.folders[0].apps == [ids[2], ids[1], hiddenChild, missing])
        let scopedFolderSorted = try grouped.reorganized(options: options, displayed: grouped.order) { needed in
            requested = needed
            return groupMetadata.filter { needed.contains($0.key) }
        }
        precondition(scopedFolderSorted == folderSorted && requested.contains(folder.id) && requested.contains(ids[1]) && !requested.contains(ids[12]), "文件夹内部排序仅准备选中页文件夹成员")
        options.sortFolderContents = false
        _ = try grouped.reorganized(options: options, displayed: grouped.order) { needed in
            requested = needed
            return groupMetadata.filter { needed.contains($0.key) }
        }
        precondition(!requested.contains(ids[1]) && !requested.contains(ids[2]), "关闭内部排序不请求文件夹成员")
        options.sortFolderContents = true
        var explicit = Layout(); explicit.order = Array(ids.prefix(5)); explicit.pageStarts = [ids[2]]; explicit.sort = "custom"
        var explicitOptions = ArrangeOptions(); explicitOptions.pages = [1]; explicitOptions.sort = .name
        let explicitSorted = try explicit.reorganized(options: explicitOptions, displayed: explicit.order, metadata: metadata)
        precondition(explicitSorted.displayPages(explicitSorted.order) == [Array(ids[0..<2]), Array(ids[2..<5].reversed())], "整理导入的第二页不能触碰第一短页")
        explicit.sort = "name"
        let nameDisplayed = Array(explicit.order.reversed())
        var currentOptions = ArrangeOptions(); currentOptions.pages = [0]
        let preserveDisplayed = try explicit.reorganized(options: currentOptions, displayed: nameDisplayed, metadata: metadata)
        precondition(preserveDisplayed.order == nameDisplayed, "非自定义排序下整理当前顺序必须使用实际显示顺序")
        let red = try IconColorRank.value(rgba: [255,0,0,255]), green = try IconColorRank.value(rgba: [0,255,0,255]), blue = try IconColorRank.value(rgba: [0,0,255,255])
        let black = try IconColorRank.value(rgba: [0,0,0,255]), white = try IconColorRank.value(rgba: [255,255,255,255])
        precondition(red < green && green < blue && blue < black && black < white)
        let transparentEdge = try IconColorRank.value(rgba: [255,0,0,255,0,0,255,0])
        precondition(transparentEdge == red, "透明边缘不应改变颜色")
        do { _ = try IconColorRank.value(rgba: [0,0,0,0]); fatalError("全透明图标应显式报告不可分析") } catch LayoutError.invalid { }
        options.sort = .color; groupMetadata[ids[0]]?.color = nil
        do { _ = try grouped.reorganized(options: options, displayed: grouped.order, metadata: groupMetadata); fatalError("颜色缺失不得假装已完成") } catch LayoutError.invalid { }
        options.sort = .name; options.apple = .first; groupMetadata[ids[0]]?.isApple = nil
        do { _ = try grouped.reorganized(options: options, displayed: grouped.order, metadata: groupMetadata); fatalError("需要 Apple 归属时必须验证元数据") } catch LayoutError.invalid { }
        try artworkAndStoreScope()
        print("PASS: selected/all-page sorting, cross-page scope, Apple/folder placement, stable unknown dates, ungroup overflow, hidden/offline preservation, color ordering and errors")
    }
    @MainActor static func artworkAndStoreScope() throws {
        func icon(_ color: NSColor) -> NSImage {
            let image = NSImage(size: NSSize(width: 32, height: 32))
            image.lockFocus(); color.setFill(); NSRect(x: 0, y: 0, width: 32, height: 32).fill(); image.unlockFocus()
            return image
        }
        let red = icon(.red), green = icon(.green)
        var cache = ArtworkColorCache(), analyses = 0
        func analyze(_ image: NSImage) throws -> Double { analyses += 1; return try AppArtwork.colorRank(image) }
        let first = try cache.value(for: "app", image: red, modified: nil, analyze: analyze)
        let same = try cache.value(for: "app", image: red, modified: nil, analyze: analyze)
        precondition(first == same && analyses == 1, "同一图标只分析一次颜色")
        _ = try cache.value(for: "app", image: red, modified: Date(timeIntervalSince1970: 1), analyze: analyze)
        let changed = try cache.value(for: "app", image: green, modified: Date(timeIntervalSince1970: 1), analyze: analyze)
        precondition(analyses == 3 && changed != first, "文件修订或图像身份改变重新分析")
        cache.retain([])
        _ = try cache.value(for: "app", image: green, modified: nil, analyze: analyze)
        precondition(analyses == 4, "删除的应用缓存被清理")
        let broken = NSImage(size: NSSize(width: 32, height: 32))
        do { _ = try cache.value(for: "broken", image: broken, modified: nil, analyze: analyze); fatalError("图标分析失败不得缓存成功") } catch LayoutError.invalid { }
        _ = try cache.value(for: "broken", image: red, modified: nil, analyze: analyze)
        precondition(analyses == 6, "失败后使用有效图标重新分析")
        _ = try cache.value(for: "broken", image: red, modified: nil, revision: 1, analyze: analyze)
        _ = try cache.value(for: "broken", image: red, modified: nil, revision: 1, analyze: analyze)
        precondition(analyses == 7, "图标内容事件即使图像身份和目录mtime不变也重新分析一次")

        let store = Store(stateURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("scoped-colors.json"))
        let ids = (0..<7).map { "/Applications/Scoped\($0).app" }
        store.layout.columns = 3; store.layout.rows = 2; store.layout.order = ids
        store.apps = Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
            (id, Application(id: id, name: id, icon: index == 6 ? broken : (index % 2 == 0 ? red : green), searchText: id))
        })
        var options = ArrangeOptions(); options.pages = [0]; options.sort = .color
        try store.reorganize(options, displayed: ids)
        precondition(store.layout.order.last == ids[6], "当前页颜色整理不解码其他页图标")
        options.pages = [1]
        do { try store.reorganize(options, displayed: store.visible); fatalError("实际选中无效图标仍须报告失败") } catch LayoutError.invalid { }
        print("PASS: scoped metadata preparation, unused Apple metadata, image identity/revision color cache, removal and decoding errors")
    }
}
