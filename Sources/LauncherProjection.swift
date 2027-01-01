// 启动台列表投影与分页缓存引擎：负责搜索过滤、别名匹配、排序规则与分页切片计算。
// 按布局字段影响粒度分级失效缓存，避免指针移动、焦点变更与切页重复执行搜索或排序。

import Foundation

/// 维护当前展示所需的可见项列表与分页数组缓存，并协同 Locale 敏感的搜索与排序缓存。
@MainActor final class LauncherProjection {
    // 仅保留当前这一份投影缓存；指针移动、焦点变更与切页不改变成员及顺序，绝不重复搜索或排序。
    private var visibleCache: [String]?
    private var pagesCache: [[String]]?
    func invalidateProjection() { visibleCache = nil; pagesCache = nil }
    func applicationsChanged() { searchOrder.invalidate(); invalidateProjection() }
    /// 按字段变更范围精确失效：仅行列数或分页起点变动时复用 visibleCache，仅重建 pagesCache。
    func layoutChanged(from oldValue: Layout, to layout: Layout) {
        if layout.sort != oldValue.sort || layout.descending != oldValue.descending ||
            layout.aliases != oldValue.aliases ||
            (layout.sort == "used" && layout.lastOpened != oldValue.lastOpened) {
            searchOrder.invalidate()
        }
        if layout.order != oldValue.order || layout.folders != oldValue.folders ||
            layout.hidden != oldValue.hidden || layout.aliases != oldValue.aliases ||
            layout.showHiddenInSearch != oldValue.showHiddenInSearch ||
            layout.sort != oldValue.sort || layout.descending != oldValue.descending ||
            (layout.sort == "used" && layout.lastOpened != oldValue.lastOpened) {
            invalidateProjection()
        } else if layout.columns != oldValue.columns || layout.rows != oldValue.rows || layout.pageStarts != oldValue.pageStarts {
            pagesCache = nil
        }
    }
    func pages(layout: Layout, apps: [String: Application], query: String, openFolder: String?) -> [[String]] {
        _ = refreshSearchLocale()
        if let pagesCache { return pagesCache }
        let result = layout.displayPages(visible(layout: layout, apps: apps, query: query, openFolder: openFolder), folder: openFolder, preserve: query.isEmpty && layout.sort == "custom")
        pagesCache = result
        return result
    }
    private var aliasSearch = NameSearchCache()
    private var searchOrder = SearchOrderCache()
    var searchOrderBuildCount: Int { searchOrder.buildCount }
    private func refreshSearchLocale() -> Locale {
        let locale = Locale.current
        if aliasSearch.useLocale(locale) { searchOrder.invalidate(); invalidateProjection() }
        return locale
    }
    /// 计算当前视图上下文（搜索 / 文件夹 / 主页面）下的有序可见项列表并写入缓存。
    func visible(layout: Layout, apps: [String: Application], query: String, openFolder: String?) -> [String] {
        let locale = refreshSearchLocale()
        if let visibleCache { return visibleCache }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var ids: [String]
        if !search.isEmpty {
            aliasSearch.synchronize(aliases: layout.aliases, applicationIDs: Set(layout.aliases.keys.filter { apps[$0] != nil }), locale: locale)
            let matched = searchOrder.ordered(Array(apps.keys), locale: locale, by: { sortsBefore($0, $1, layout: layout, apps: apps) }).filter { id in
                guard let app = apps[id] else { return false }
                return (!layout.hidden.contains(id) || layout.showHiddenInSearch) &&
                    (app.searchText.localizedStandardContains(search) || aliasSearch.text(for: id)?.localizedStandardContains(search) == true)
            }
            ids = ranked(matched, query: search, layout: layout, apps: apps, locale: locale)
        } else if let folder = openFolder {
            ids = layout.folders.first { $0.id == folder }?.apps ?? []
        } else { ids = layout.order }
        let folderIDs = Set(layout.folders.map(\.id))
        ids = ids.filter { id in
            if folderIDs.contains(id) { return true }
            return apps[id] != nil && (!layout.hidden.contains(id) || (!search.isEmpty && layout.showHiddenInSearch))
        }
        if search.isEmpty && layout.sort != "custom" { ids.sort(by: { sortsBefore($0, $1, layout: layout, apps: apps) }) }
        visibleCache = ids
        return ids
    }
    /// 按当前布局排序规则重排给定 ID 列表，用于将动态排序视图固化为自定义顺序。
    func sorted(_ ids: [String], layout: Layout, apps: [String: Application]) -> [String] {
        ids.sorted { sortsBefore($0, $1, layout: layout, apps: apps) }
    }
    private func isSystem(_ id: String, apps: [String: Application]) -> Bool {
        if let app = apps[id] { return app.isSystemApplication }
        return id.hasPrefix("/System/Applications/")
    }
    private static let searchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    /// 搜索匹配度排序：完全匹配 > 前缀匹配 > 拼音首字母/词首匹配 > 子串匹配。
    /// 同档保持全局搜索顺序作为稳定次序，别名与原名称同等权重。
    private func ranked(_ ids: [String], query: String, layout: Layout, apps: [String: Application], locale: Locale) -> [String] {
        guard ids.count > 1 else { return ids }
        let ranks = ids.map { searchRank($0, query: query, layout: layout, apps: apps, locale: locale) }
        return ids.indices.sorted { lhs, rhs in
            ranks[lhs] != ranks[rhs] ? ranks[lhs] < ranks[rhs] : lhs < rhs
        }.map { ids[$0] }
    }
    private func searchRank(_ id: String, query: String, layout: Layout, apps: [String: Application], locale: Locale) -> Int {
        guard let app = apps[id] else { return 4 }
        var names = [app.name]
        if let alias = layout.aliases[id], alias != app.name { names.append(alias) }
        var rank = 4
        for name in names {
            guard let range = name.range(of: query, options: Self.searchOptions, locale: locale) else { continue }
            if range.lowerBound == name.startIndex {
                if range.upperBound == name.endIndex { return 0 }
                rank = min(rank, 1)
            }
        }
        guard rank > 1 else { return rank }
        var texts = names
        texts.append(app.searchText)
        if let aliasText = aliasSearch.text(for: id) { texts.append(aliasText) }
        if texts.contains(where: { matchesWordStart(query, in: $0, locale: locale) }) { rank = min(rank, 3) }
        return rank
    }
    /// 查询是否落在任一名称或检索串的词首（含拼音词首与首字母），而非仅出现在词中。
    private func matchesWordStart(_ query: String, in text: String, locale: Locale) -> Bool {
        var start = text.startIndex
        while start < text.endIndex,
              let range = text.range(of: query, options: Self.searchOptions, range: start..<text.endIndex, locale: locale) {
            if range.lowerBound == text.startIndex { return true }
            let previous = text[text.index(before: range.lowerBound)]
            if !previous.isLetter && !previous.isNumber { return true }
            start = text.index(after: range.lowerBound)
        }
        return false
    }
    private func sortsBefore(_ a: String, _ b: String, layout: Layout, apps: [String: Application]) -> Bool {
        let aSystem = isSystem(a, apps: apps), bSystem = isSystem(b, apps: apps)
        if aSystem != bSystem { return aSystem }
        let result: ComparisonResult
        switch layout.sort {
        case "used": result = (layout.lastOpened[b] ?? .distantPast).compare(layout.lastOpened[a] ?? .distantPast)
        case "added": result = (apps[b]?.added ?? .distantPast).compare(apps[a]?.added ?? .distantPast)
        default: result = Self.name(a, layout: layout, apps: apps).localizedStandardCompare(Self.name(b, layout: layout, apps: apps))
        }
        let ordered = result == .orderedSame ? a.compare(b) : result
        return layout.descending ? ordered == .orderedDescending : ordered == .orderedAscending
    }
    static func name(_ id: String, layout: Layout, apps: [String: Application]) -> String { layout.aliases[id] ?? apps[id]?.name ?? layout.folders.first(where: { $0.id == id })?.name ?? URL(fileURLWithPath: id).deletingPathExtension().lastPathComponent }
}
