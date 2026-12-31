// 旧版 macOS 启动台（Launchpad）SQLite 数据库的只读解析与布局转换：还原应用顺序、文件夹与显式分页。
// 旧数据库可能残留于系统用户目录或旧 Dock 支持目录，仅复制到内存模型，不回写原库。

import Foundation
import SQLite3

/// 旧版启动台数据库中的应用条目（标题与 Bundle ID 来自 apps 表）。
struct LegacyLaunchpadApp: Hashable {
    let title: String
    let bundleID: String
}

/// 旧版启动台页面与文件夹层级结构。
enum LegacyLaunchpadEntry: Equatable {
    case application(LegacyLaunchpadApp)
    case folder(name: String, pages: [[LegacyLaunchpadApp]])
}

/// 旧版启动台完整分页快照，每个数组代表一个显式页面。
struct LegacyLaunchpadSnapshot: Equatable {
    let pages: [[LegacyLaunchpadEntry]]
}

/// 旧版布局转换结果：包含最终布局及确认弹窗所需的统计信息。
struct LegacyLaunchpadImportResult {
    let layout: Layout
    let pageCount: Int
    let folderCount: Int
    let applicationCount: Int
    let skippedTitles: [String]
}

enum LegacyLaunchpad {
    /// 按优先级返回可尝试读取的旧版启动台数据库路径：系统用户目录优先，其次旧版 Dock 支持目录。
    static func defaultDatabaseURLs(fileManager: FileManager = .default) -> [URL] {
        var urls: [URL] = []
        let userDirectory = fileManager.temporaryDirectory.deletingLastPathComponent()
        urls.append(userDirectory.appendingPathComponent("0").appendingPathComponent("com.apple.dock.launchpad/db/db"))
        let dockDirectory = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dock", isDirectory: true)
        if let entries = try? fileManager.contentsOfDirectory(at: dockDirectory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            let databases = entries.filter { $0.pathExtension.lowercased() == "db" }.sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return left > right
            }
            urls.append(contentsOf: databases)
        }
        return urls
    }

    /// 读取自动探测到的第一个有效旧版数据库；全部不存在或不可读时返回 nil 以便回退到手动选择。
    static func loadDefault(fileManager: FileManager = .default) -> (url: URL, snapshot: LegacyLaunchpadSnapshot)? {
        for url in defaultDatabaseURLs(fileManager: fileManager) where fileManager.fileExists(atPath: url.path) {
            if let snapshot = try? load(from: url) { return (url, snapshot) }
        }
        return nil
    }

    /// 以只读方式解析旧版启动台数据库，跳过占位页、版本页及孤儿条目。
    static func load(from url: URL) throws -> LegacyLaunchpadSnapshot {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw LayoutError.invalid("无法读取旧版启动台数据库：\(url.path)")
        }
        let database = try SQLiteDatabase(path: url.path)
        guard try database.tableExists("items"), try database.tableExists("apps") else {
            throw LayoutError.invalid("不是有效的旧版启动台数据库")
        }
        var apps: [Int: LegacyLaunchpadApp] = [:]
        try database.rows("SELECT item_id, COALESCE(title, ''), COALESCE(bundleid, '') FROM apps") { statement in
            let id = Int(sqlite3_column_int64(statement, 0))
            let title = columnText(statement, 1).trimmingCharacters(in: .whitespacesAndNewlines)
            let bundleID = columnText(statement, 2).trimmingCharacters(in: .whitespacesAndNewlines)
            apps[id] = LegacyLaunchpadApp(title: title, bundleID: bundleID)
        }
        var groups: [Int: String] = [:]
        if try database.tableExists("groups") {
            try database.rows("SELECT item_id, COALESCE(title, '') FROM groups") { statement in
                groups[Int(sqlite3_column_int64(statement, 0))] = columnText(statement, 1).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        var rows: [LegacyLaunchpadRow] = []
        try database.rows("SELECT rowid, COALESCE(uuid, ''), COALESCE(type, 0), COALESCE(parent_id, 0), COALESCE(ordering, 0) FROM items") { statement in
            rows.append(LegacyLaunchpadRow(
                id: Int(sqlite3_column_int64(statement, 0)),
                uuid: columnText(statement, 1),
                type: Int(sqlite3_column_int64(statement, 2)),
                parentID: Int(sqlite3_column_int64(statement, 3)),
                ordering: Int(sqlite3_column_int64(statement, 4))))
        }
        var configuredRoot: Int?
        if try database.tableExists("dbinfo") {
            try database.rows("SELECT value FROM dbinfo WHERE key = 'launchpad_root' LIMIT 1") { statement in
                configuredRoot = Int(columnText(statement, 0).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        let rootID: Int
        if let configuredRoot, rows.contains(where: { $0.id == configuredRoot }) {
            rootID = configuredRoot
        } else if let root = rows.first(where: { $0.type == 1 && $0.uuid.caseInsensitiveCompare("ROOTPAGE") == .orderedSame }) {
            rootID = root.id
        } else if let root = rows.first(where: { $0.type == 1 && !isSpecialUUID($0.uuid) }) {
            rootID = root.id
        } else {
            throw LayoutError.invalid("不是有效的旧版启动台数据库：缺少根页面")
        }
        let sorted = rows.sorted { $0.ordering != $1.ordering ? $0.ordering < $1.ordering : $0.id < $1.id }
        var children: [Int: [LegacyLaunchpadRow]] = [:]
        for row in sorted where !isSpecialUUID(row.uuid) {
            children[row.parentID, default: []].append(row)
        }

        func appEntry(_ row: LegacyLaunchpadRow) -> LegacyLaunchpadEntry? {
            guard let app = apps[row.id] else { return nil }
            return .application(app)
        }
        func folderEntry(_ row: LegacyLaunchpadRow) -> LegacyLaunchpadEntry? {
            let folderChildren = children[row.id] ?? []
            var pages: [[LegacyLaunchpadApp]] = []
            for child in folderChildren where child.type == 3 {
                let members = (children[child.id] ?? []).filter { $0.type == 4 }.compactMap { apps[$0.id] }
                if !members.isEmpty { pages.append(members) }
            }
            // 极早期数据库可能直接把应用挂在文件夹节点下。
            if pages.isEmpty {
                let direct = folderChildren.filter { $0.type == 4 }.compactMap { apps[$0.id] }
                if !direct.isEmpty { pages.append(direct) }
            }
            guard !pages.isEmpty else { return nil }
            return .folder(name: groups[row.id] ?? "", pages: pages)
        }
        func entries(_ pageID: Int) -> [LegacyLaunchpadEntry] {
            var result: [LegacyLaunchpadEntry] = []
            for child in children[pageID] ?? [] {
                switch child.type {
                case 4:
                    if let entry = appEntry(child) { result.append(entry) }
                case 2:
                    if let entry = folderEntry(child) { result.append(entry) }
                default:
                    break
                }
            }
            return result
        }

        var pages: [[LegacyLaunchpadEntry]] = []
        let pageRows = (children[rootID] ?? []).filter { $0.type == 3 }
        if pageRows.isEmpty {
            let direct = entries(rootID)
            if !direct.isEmpty { pages.append(direct) }
        } else {
            for page in pageRows {
                let pageEntries = entries(page.id)
                if !pageEntries.isEmpty { pages.append(pageEntries) }
            }
        }
        return LegacyLaunchpadSnapshot(pages: pages)
    }

    /// 将旧版快照转换为自定义排序布局：保留 base 的外观与其他设置，仅替换结构字段。
    static func convert(_ snapshot: LegacyLaunchpadSnapshot, base: Layout, resolve: (LegacyLaunchpadApp) -> String?) throws -> LegacyLaunchpadImportResult {
        var order: [String] = []
        var pageStarts: [String] = []
        var folders: [Folder] = []
        var claimed = Set<String>()
        var skippedTitles: [String] = []
        var skippedSeen = Set<String>()
        var pageCount = 0
        var folderCount = 0
        var applicationCount = 0

        func place(_ app: LegacyLaunchpadApp, into destination: inout [String]) -> String? {
            guard let path = resolve(app) else {
                let label = app.title.isEmpty ? "未知应用" : app.title
                if skippedSeen.insert(label).inserted { skippedTitles.append(label) }
                return nil
            }
            guard claimed.insert(path).inserted else { return nil }
            destination.append(path)
            applicationCount += 1
            return path
        }

        for page in snapshot.pages {
            var items: [String] = []
            for entry in page {
                switch entry {
                case .application(let app):
                    _ = place(app, into: &items)
                case .folder(let name, let pages):
                    var members: [String] = []
                    var memberStarts: [String] = []
                    var fallbackName = ""
                    for folderPage in pages {
                        var placed: [String] = []
                        for app in folderPage {
                            if place(app, into: &placed) != nil, fallbackName.isEmpty {
                                fallbackName = app.title
                            }
                        }
                        guard let first = placed.first else { continue }
                        if !members.isEmpty { memberStarts.append(first) }
                        members.append(contentsOf: placed)
                    }
                    guard !members.isEmpty else { continue }
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedName = trimmed.isEmpty ? (fallbackName.isEmpty ? "文件夹" : fallbackName) : trimmed
                    let folder = Folder(name: resolvedName, apps: members, pageStarts: memberStarts.isEmpty ? nil : memberStarts)
                    folders.append(folder)
                    folderCount += 1
                    items.append(folder.id)
                }
            }
            guard !items.isEmpty else { continue }
            if !order.isEmpty { pageStarts.append(items[0]) }
            order.append(contentsOf: items)
            pageCount += 1
        }
        guard !order.isEmpty else {
            throw LayoutError.invalid("未能从旧版启动台匹配到本机已安装的应用")
        }
        var imported = base
        imported.order = order
        imported.pageStarts = pageStarts.isEmpty ? nil : pageStarts
        imported.folders = folders
        imported.sort = "custom"
        imported.descending = false
        let ids = Set(order).union(folders.flatMap(\.apps))
        imported.hidden.formIntersection(ids)
        imported.aliases = imported.aliases.filter { ids.contains($0.key) }
        imported.lastOpened = imported.lastOpened.filter { ids.contains($0.key) }
        _ = try imported.validated()
        return LegacyLaunchpadImportResult(layout: imported, pageCount: pageCount, folderCount: folderCount,
                                           applicationCount: applicationCount, skippedTitles: skippedTitles)
    }

    private static func isSpecialUUID(_ uuid: String) -> Bool {
        let value = uuid.uppercased()
        return value == "ROOTPAGE" || value == "HOLDINGPAGE" || value.hasPrefix("ROOTPAGE_") || value.hasPrefix("HOLDINGPAGE_")
    }

    private static func columnText(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let raw = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: raw)
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct LegacyLaunchpadRow {
    let id: Int
    let uuid: String
    let type: Int
    let parentID: Int
    let ordering: Int
}

private final class SQLiteDatabase {
    private let handle: OpaquePointer

    init(path: String) throws {
        var database: OpaquePointer?
        let code = sqlite3_open_v2(path, &database, SQLITE_OPEN_READONLY, nil)
        guard code == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "错误码 \(code)"
            if let database { sqlite3_close(database) }
            throw LayoutError.invalid("无法读取旧版启动台数据库：\(message)")
        }
        handle = database
        sqlite3_busy_timeout(handle, 1000)
    }

    deinit { sqlite3_close(handle) }

    func tableExists(_ name: String) throws -> Bool {
        var exists = false
        try rows("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1",
                 bind: { statement in sqlite3_bind_text(statement, 1, name, -1, sqliteTransient) }) { _ in
            exists = true
        }
        return exists
    }

    func rows(_ sql: String, bind: ((OpaquePointer) -> Void)? = nil, _ map: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw LayoutError.invalid("不是有效的旧版启动台数据库：\(String(cString: sqlite3_errmsg(handle)))")
        }
        defer { sqlite3_finalize(statement) }
        bind?(statement)
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW { map(statement) }
            else if code == SQLITE_DONE { break }
            else { throw LayoutError.invalid("读取旧版启动台数据库失败：\(String(cString: sqlite3_errmsg(handle)))") }
        }
    }
}
