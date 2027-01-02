// 启动台持久化布局数据模型与结构变更规则：定义 Layout、Folder、分页返回策略及拖拽意图。
// 负责 v1/v2/v3/v4 向后兼容解码、结构不变量校验以及分组、移动与放置变换。

import Foundation

/// 触控板捏合手势开关：与系统启动台一致，仅提供四指（拇指加三指）捏合。
enum PinchMode: String, Codable, CaseIterable {
    case off, four

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        // 兼容曾保存过的三指/五指及“四指或五指”模式，统一收敛为四指捏合。
        switch raw {
        case "off": self = .off
        case "four", "fourOrFive", "three", "five": self = .four
        default: throw DecodingError.dataCorruptedError(in: container, debugDescription: "未知触控板捏合模式：\(raw)")
        }
    }
}

/// 启动台文件夹：维护内部应用路径顺序及可选显式分页边界。
struct Folder: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var apps: [String]
    var pageStarts: [String]? = nil
}
/// 启动台完整配置与网格布局模型（v4），同时作为 JSON 持久化与备份交换格式。
struct Layout: Codable, Equatable {
    var version = 4
    var order: [String] = []
    var pageStarts: [String]? = nil
    var folders: [Folder] = []
    var hidden: Set<String> = []
    var lastOpened: [String: Date] = [:]
    var aliases: [String: String] = [:]
    var columns = 7
    var rows = 5
    var iconSize = 116.0
    var scrolling = false
    var hideDock = true
    var hideNames = false
    var showHiddenInSearch = false
    var resetPage = true
    var resetPageDelay = 0
    var sort = "name"
    var descending = false
    var sources: [String] = []
    var disabledSources: Set<String> = []
    var hotCorner = "off"
    var screen = "cursor"
    var background = "wallpaper"
    var dimming = 0.30
    var shortcut = "f4"
    var customShortcut: KeyShortcut? = nil
    var showMenuBarIcon = true
    var showDockIcon = false
    var optionUninstall = true
    var pinchMode: PinchMode = .off
    var iconStyle: IconStyle = .classic

    init() {}
    private enum LegacyCodingKeys: String, CodingKey { case systemLaunchKey }
    enum CodingKeys: String, CodingKey { case version, order, pageStarts, folders, hidden, lastOpened, aliases, columns, rows, iconSize, scrolling, hideDock, hideNames, showHiddenInSearch, resetPage, resetPageDelay, sort, descending, sources, disabledSources, hotCorner, screen, background, dimming, shortcut, customShortcut, showMenuBarIcon, showDockIcon, optionUninstall, pinchMode, iconStyle }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let legacyValues = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let legacySystemLaunchKey = try legacyValues.decodeIfPresent(Bool.self, forKey: .systemLaunchKey) ?? false
        let sourceVersion = try values.decode(Int.self, forKey: .version)
        guard (1...4).contains(sourceVersion) else { throw LayoutError.invalid("不支持的备份版本：\(sourceVersion)") }
        order = try values.decode([String].self, forKey: .order)
        pageStarts = try values.decodeIfPresent([String].self, forKey: .pageStarts)
        folders = try values.decode([Folder].self, forKey: .folders)
        hidden = try values.decode(Set<String>.self, forKey: .hidden)
        // v4 默认隐藏与启动台用途重复的系统 Apps；升级时迁移一次，v4 中取消隐藏后保持用户选择。
        if sourceVersion < 4 { hidden.insert("/System/Applications/Apps.app") }
        lastOpened = try values.decode([String: Date].self, forKey: .lastOpened)
        // 早期布局未支持应用显示名覆盖。
        aliases = try values.decodeIfPresent([String: String].self, forKey: .aliases) ?? [:]
        columns = try values.decode(Int.self, forKey: .columns)
        rows = try values.decode(Int.self, forKey: .rows)
        iconSize = try values.decode(Double.self, forKey: .iconSize)
        scrolling = try values.decode(Bool.self, forKey: .scrolling)
        // 新增程序坞隐藏选项默认开启，既有布局升级后与全屏启动台行为一致。
        hideDock = try values.decodeIfPresent(Bool.self, forKey: .hideDock) ?? true
        hideNames = try values.decode(Bool.self, forKey: .hideNames)
        showHiddenInSearch = try values.decode(Bool.self, forKey: .showHiddenInSearch)
        resetPage = try values.decode(Bool.self, forKey: .resetPage)
        // 早期版本仅提供始终/从不两种选择，默认沿用 0 秒延迟语义。
        resetPageDelay = try values.decodeIfPresent(Int.self, forKey: .resetPageDelay) ?? 0
        // 新增的 Option 卸载手势对既有布局默认开启。
        optionUninstall = try values.decodeIfPresent(Bool.self, forKey: .optionUninstall) ?? true
        // 手势功能上线前创建的布局不启用全局触控监听。
        pinchMode = try values.decodeIfPresent(PinchMode.self, forKey: .pinchMode) ?? .off
        iconStyle = try values.decodeIfPresent(IconStyle.self, forKey: .iconStyle) ?? .classic
        let decodedSort = try values.decode(String.self, forKey: .sort)
        let decodedDescending = try values.decode(Bool.self, forKey: .descending)
        sources = try values.decode([String].self, forKey: .sources)
        // 早期布局默认扫描全部自定义来源。
        disabledSources = values.contains(.disabledSources) ? try values.decode(Set<String>.self, forKey: .disabledSources) : []
        hotCorner = try values.decode(String.self, forKey: .hotCorner)
        screen = try values.decode(String.self, forKey: .screen)
        let decodedBackground = try values.decode(String.self, forKey: .background)
        // 背景深度上限由 0.8 收窄到 0.5，旧布局与旧备份按新上限收敛而不是判定为无效。
        dimming = min(max(0, try values.decode(Double.self, forKey: .dimming)), 0.5)
        // v3 起移除排序方式与毛玻璃选项：旧布局统一迁移为按名称排序加系统应用优先、系统壁纸背景。
        if sourceVersion < 3 {
            sort = "name"
            descending = false
            background = "wallpaper"
        } else {
            sort = decodedSort
            descending = decodedDescending
            background = decodedBackground
        }
        shortcut = try values.decode(String.self, forKey: .shortcut)
        // 旧版独立的“系统 F4 键”已合并到单一 F4（启动台键）选项。
        if legacySystemLaunchKey { shortcut = "f4" }
        if sourceVersion >= 2 {
            customShortcut = try values.decodeIfPresent(KeyShortcut.self, forKey: .customShortcut)
            showMenuBarIcon = try values.decode(Bool.self, forKey: .showMenuBarIcon)
            showDockIcon = try values.decode(Bool.self, forKey: .showDockIcon)
        }
        // v1 版本同时显示菜单栏与 Dock 图标且无自定义快捷键，迁移时保留该行为。
        if sourceVersion == 1 { showDockIcon = true }
        version = 4
    }

    /// 校验参数合法性与结构不变量（无重复、无嵌套文件夹、应用路径为绝对路径且分页边界有效）。
    func validated() throws -> Layout {
        guard version == 4 else { throw LayoutError.invalid("不支持的备份版本：\(version)") }
        guard (3...12).contains(columns), (2...8).contains(rows), (40...140).contains(iconSize), (0...0.5).contains(dimming),
              ["custom", "name", "added", "used"].contains(sort), ["off", "tl", "tr", "bl", "br"].contains(hotCorner),
              ScreenTarget(rawValue: screen) != nil, background == "wallpaper",
              ["optionSpace", "controlSpace", "f4", "off", "custom"].contains(shortcut) else { throw LayoutError.invalid("备份包含无效设置") }
        if let customShortcut { _ = try customShortcut.validated() }
        guard PageReturnPolicy(rawValue: resetPageDelay) != nil, resetPageDelay >= 0 else { throw LayoutError.invalid("返回首页的等待时间无效") }
        if shortcut == "custom", customShortcut == nil { throw LayoutError.invalid("自定义快捷键缺少键位数据") }
        guard disabledSources.isSubset(of: Set(sources)) else { throw LayoutError.invalid("停用的应用来源不在来源列表中") }
        let ids = folders.map(\.id)
        let members = folders.flatMap(\.apps)
        guard aliases.allSatisfy({ $0.key.hasPrefix("/") && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw LayoutError.invalid("备份中的应用显示名称无效")
        }
        guard Set(ids).count == ids.count, Set(order).count == order.count, Set(members).count == members.count,
              folders.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.apps.contains(where: { ids.contains($0) }) }),
              members.allSatisfy({ !order.contains($0) }), ids.allSatisfy({ order.contains($0) }),
              (order.filter { !ids.contains($0) } + members + Array(hidden) + sources).allSatisfy({ $0.hasPrefix("/") }) else { throw LayoutError.invalid("备份中的应用或文件夹结构无效") }
        try PageLayout.validate(pageStarts, order: order)
        for folder in folders { try PageLayout.validate(folder.pageStarts, order: folder.apps) }
        return self
    }
    mutating func renameApplication(_ path: String, to value: String, originalName: String) throws {
        guard path.hasPrefix("/"), order.contains(path) || folders.contains(where: { $0.apps.contains(path) }) else {
            throw LayoutError.invalid("重命名的应用不在布局中")
        }
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == originalName { aliases.removeValue(forKey: path) }
        else { aliases[path] = name }
    }
    var pageReturnPolicy: PageReturnPolicy {
        get { resetPage ? PageReturnPolicy(rawValue: resetPageDelay)! : .never }
        set { resetPage = newValue != .never; resetPageDelay = max(0, newValue.rawValue) }
    }
    /// 将新扫描到的应用路径追加到顶层末尾，并清理空文件夹。
    mutating func reconcile(_ paths: [String]) {
        let known = Set(order + folders.flatMap(\.apps))
        order += paths.filter { !known.contains($0) }
        // 保留暂时不可用的应用占位，使可移除磁盘等来源重新挂载后仍保持原位置。
        removeEmptyFolders()
    }
    mutating func removeFromLayout(_ ids: Set<String>) {
        detachFromLayout(ids)
        removeEmptyFolders()
    }
    /// 隐藏应用并将文件夹内成员移回顶层，避免产生空壳文件夹。
    mutating func hide(_ ids: Set<String>) {
        hidden.formUnion(ids)
        var moved: [String] = []
        for index in folders.indices {
            let members = folders[index].apps.filter { ids.contains($0) }
            guard !members.isEmpty else { continue }
            folders[index].pageStarts = PageLayout.removing(ids, order: folders[index].apps, starts: folders[index].pageStarts)
            folders[index].apps.removeAll { ids.contains($0) }
            moved += members.filter { !order.contains($0) && !moved.contains($0) }
        }
        order += moved
        removeEmptyFolders()
    }
    mutating func removeEmptyFolders() {
        let empty = Set(folders.filter { $0.apps.isEmpty }.map(\.id))
        guard !empty.isEmpty else { return }
        pageStarts = PageLayout.removing(empty, order: order, starts: pageStarts)
        order.removeAll { empty.contains($0) }
        folders.removeAll { empty.contains($0.id) }
    }
    /// 移动操作可能暂时清空目标容器自身；仅在所有拆离与插入步骤完成后再裁剪空文件夹，
    /// 避免文件夹内重排误删该容器。
    private mutating func detachFromLayout(_ ids: Set<String>) {
        pageStarts = PageLayout.removing(ids, order: order, starts: pageStarts)
        order.removeAll { ids.contains($0) }
        for i in folders.indices {
            folders[i].pageStarts = PageLayout.removing(ids, order: folders[i].apps, starts: folders[i].pageStarts)
            folders[i].apps.removeAll { ids.contains($0) }
        }
    }
    /// 将指定应用合组为新文件夹，并尽量锚定在首个顶层成员原位置（同步更新分页边界）。
    mutating func group(_ apps: [String], name: String) {
        let members = apps.filter { !folders.map(\.id).contains($0) }
        guard !members.isEmpty else { return }
        let anchor = order.first { members.contains($0) }
        let folder = Folder(name: name, apps: members)
        if let anchor, let index = order.firstIndex(of: anchor) {
            PageLayout.replacing(anchor, with: folder.id, starts: &pageStarts)
            order[index] = folder.id
        }
        detachFromLayout(Set(members))
        folders.append(folder)
        if anchor == nil { order.append(folder.id) }
        removeEmptyFolders()
    }
    /// 解散指定文件夹，将其成员原地展开到顶层顺序中并继承原分页边界。
    mutating func ungroup(_ id: String) {
        guard let folder = folders.first(where: { $0.id == id }), let index = order.firstIndex(of: id) else { return }
        if folder.apps.isEmpty { removeEmptyFolders(); return }
        PageLayout.replacing(id, with: folder.apps.first, starts: &pageStarts)
        order.remove(at: index)
        order.insert(contentsOf: folder.apps, at: index)
        folders.removeAll { $0.id == id }
    }
    mutating func move(_ ids: [String], before target: String?, into folder: String? = nil) {
        guard !ids.contains(target ?? ""), !ids.contains(folder ?? "") else { return }
        if let folder, let index = folders.firstIndex(where: { $0.id == folder }), ids.allSatisfy({ id in !folders.contains { $0.id == id } }) {
            detachFromLayout(Set(ids))
            folders[index].apps += ids
        } else if folder == nil {
            detachFromLayout(Set(ids))
            let index = target.flatMap { order.firstIndex(of: $0) } ?? order.count
            if let target { PageLayout.replacing(target, with: ids.first, starts: &pageStarts) }
            order.insert(contentsOf: ids, at: index)
        }
        removeEmptyFolders()
    }
}
/// 窗口隐藏后再次展示时自动回到首页的延迟策略（rawValue 为秒数，-1 表示从不）。
enum PageReturnPolicy: Int, CaseIterable, Identifiable {
    case always = 0, seconds5 = 5, seconds15 = 15, seconds30 = 30, minute1 = 60, minutes5 = 300, never = -1
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .always: return "始终"
        case .seconds5: return "5 秒后"
        case .seconds15: return "15 秒后"
        case .seconds30: return "30 秒后"
        case .minute1: return "1 分钟后"
        case .minutes5: return "5 分钟后"
        case .never: return "从不"
        }
    }
    func shouldReturn(after elapsed: TimeInterval) -> Bool { self != .never && elapsed >= Double(rawValue) }
}
enum LayoutError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let text) = self { return text }; return nil }
}

/// 放置操作先在布局副本上执行并通过校验，确认无误后再对外展示或持久化。
enum DropIntent: Equatable {
    case before(String, String?), after(String, String?), folder(String), group(String), append(String?)
    static func pageStart(_ page: Int, size: Int, displayed: [String], moving: [String], folder: String?) -> DropIntent {
        precondition(page >= 0 && size > 0)
        let movingSet = Set(moving)
        let remaining = displayed.filter { !movingSet.contains($0) }
        return remaining.dropFirst(page * size).first.map { .before($0, folder) } ?? .append(folder)
    }
    var target: String? {
        switch self { case .before(let id, _), .after(let id, _), .folder(let id), .group(let id): return id; case .append: return nil }
    }
}
extension Layout {
    /// 在布局副本上应用拖拽放置意图并返回经 validated() 校验的结果，禁止文件夹嵌套或自拖入。
    func applyingDrop(_ ids: [String], intent: DropIntent) throws -> Layout {
        var result = self
        let folderIDs = Set(folders.map(\.id))
        let known = Set(order + folders.flatMap(\.apps))
        guard !ids.isEmpty, Set(ids).count == ids.count, ids.allSatisfy({ known.contains($0) }), !ids.contains(intent.target ?? "") else { throw LayoutError.invalid("拖动来源无效或目标包含在选择中") }
        func checkFolder(_ folder: String?) throws {
            if let folder {
                guard folderIDs.contains(folder), ids.allSatisfy({ !folderIDs.contains($0) }) else { throw LayoutError.invalid("文件夹不能放入其他文件夹") }
            }
        }
        switch intent {
        case .group(let target):
            guard order.contains(target), !folderIDs.contains(target), ids.allSatisfy({ !folderIDs.contains($0) }), hidden.isDisjoint(with: Set(ids + [target])) else { throw LayoutError.invalid("只能使用未隐藏的应用创建文件夹") }
            result.detachFromLayout(Set(ids))
            guard let position = result.order.firstIndex(of: target) else { throw LayoutError.invalid("创建文件夹的目标不存在") }
            result.order.remove(at: position)
            let folder = Folder(name: "新建文件夹", apps: [target] + ids)
            PageLayout.replacing(target, with: folder.id, starts: &result.pageStarts)
            result.folders.append(folder); result.order.insert(folder.id, at: position)
        case .folder(let folder), .append(.some(let folder)):
            try checkFolder(folder)
            result.detachFromLayout(Set(ids))
            let index = result.folders.firstIndex { $0.id == folder }!
            result.folders[index].apps.append(contentsOf: ids)
        case .append(nil):
            result.detachFromLayout(Set(ids)); result.order.append(contentsOf: ids)
        case .before(let target, let folder), .after(let target, let folder):
            try checkFolder(folder)
            let original = folder.flatMap { f in folders.first { $0.id == f }?.apps } ?? order
            guard original.contains(target) else { throw LayoutError.invalid("拖动目标不在当前页面或文件夹中") }
            result.detachFromLayout(Set(ids))
            var destination = folder.flatMap { f in result.folders.first { $0.id == f }?.apps } ?? result.order
            let offset: Int
            if case .after = intent { offset = 1 } else { offset = 0 }
            destination.insert(contentsOf: ids, at: destination.firstIndex(of: target)! + offset)
            if let folder {
                let index = result.folders.firstIndex { $0.id == folder }!
                if offset == 0 { PageLayout.replacing(target, with: ids.first, starts: &result.folders[index].pageStarts) }
                result.folders[index].apps = destination
            } else {
                if offset == 0 { PageLayout.replacing(target, with: ids.first, starts: &result.pageStarts) }
                result.order = destination
            }
        }
        result.removeEmptyFolders()
        return try result.validated()
    }
}

/// 启动台窗口显示时选择目标屏幕的策略。
enum ScreenTarget: String, CaseIterable, Identifiable {
    case main, active, cursor, dock
    var id: String { rawValue }
    var title: String {
        switch self {
        case .main: return "主屏幕"
        case .active: return "当前激活屏幕"
        case .cursor: return "鼠标所在屏幕"
        case .dock: return "Dock 所在屏幕"
        }
    }
}
