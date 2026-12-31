import AppKit
import Foundation
import SQLite3

final class FixtureDatabase {
    private let handle: OpaquePointer
    static let schema = """
    CREATE TABLE dbinfo (key TEXT PRIMARY KEY, value TEXT);
    CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid TEXT, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER);
    CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title TEXT, bundleid TEXT, storeid TEXT, category_id INTEGER, moddate REAL, bookmark BLOB);
    CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title TEXT);
    """

    init(url: URL, schema: String = FixtureDatabase.schema) throws {
        var database: OpaquePointer?
        let code = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        precondition(code == SQLITE_OK, "无法创建测试数据库")
        guard let database else { fatalError("无法创建测试数据库") }
        handle = database
        if !schema.isEmpty { try exec(schema) }
    }

    deinit { sqlite3_close(handle) }

    func exec(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &message)
        if code != SQLITE_OK {
            let text = message.map { String(cString: $0) } ?? "错误码 \(code)"
            sqlite3_free(message)
            fatalError("测试 SQL 执行失败：\(text)")
        }
    }
}

@main struct LegacyLaunchpadChecks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let defaults = LegacyLaunchpad.defaultDatabaseURLs()
        precondition(defaults.first?.path.hasSuffix("/0/com.apple.dock.launchpad/db/db") == true, "自动探测优先系统用户目录旧库")

        let dbURL = root.appendingPathComponent("legacy.db")
        try makeMainFixture(at: dbURL)
        let snapshot = try LegacyLaunchpad.load(from: dbURL)
        precondition(snapshot.pages.count == 3, "解析顶层真实页，跳过占位页、版本页与孤儿项")

        let paths = [
            "local.test.a": "/fake/应用A.app",
            "local.test.b": "/fake/应用B.app",
            "local.test.c": "/fake/应用C.app",
            "local.test.d": "/fake/应用D.app",
            "local.test.e": "/fake/应用E.app",
            "local.test.f": "/fake/应用F.app"
        ]
        let pathA = paths["local.test.a"]!
        var base = Layout()
        base.order = ["/old/placeholder.app"]
        base.sort = "name"
        base.descending = true
        base.columns = 5
        base.rows = 4
        base.iconSize = 88
        base.scrolling = true
        base.hideDock = false
        base.hideNames = true
        base.dimming = 0.42
        base.hotCorner = "tr"
        base.screen = "main"
        base.shortcut = "off"
        base.resetPageDelay = 5
        base.aliases = [pathA: "甲", "/other.app": "无关"]
        base.hidden = [pathA, "/other.app"]
        base.lastOpened = [pathA: Date(timeIntervalSince1970: 42), "/other.app": Date()]
        let result = try LegacyLaunchpad.convert(snapshot, base: base) { app in paths[app.bundleID.lowercased()] }
        let imported = try result.layout.validated()
        precondition(result.applicationCount == 6 && result.folderCount == 2 && result.pageCount == 2, "统计匹配应用、文件夹与有效页数")
        precondition(result.skippedTitles == ["缺失应用", "未知应用", "不存在应用二"], "记录未匹配应用且忽略重复与缺失元数据的条目")
        precondition(imported.sort == "custom" && imported.descending == false, "导入后切换为自定义排序")
        guard let folderTools = imported.folders.first(where: { $0.name == "工具" }),
              let folderFallback = imported.folders.first(where: { $0.name == "应用F" }) else { fatalError("缺少导入文件夹") }
        precondition(imported.order == [pathA, folderTools.id, "/fake/应用B.app", "/fake/应用E.app", folderFallback.id], "还原顶层顺序、文件夹位置与去重")
        precondition(imported.pageStarts == ["/fake/应用E.app"], "保留短页与空页裁剪后的显式分页边界")
        precondition(folderTools.apps == ["/fake/应用C.app", "/fake/应用D.app"] && folderTools.pageStarts == ["/fake/应用D.app"], "保留文件夹成员顺序与文件夹内分页")
        precondition(folderFallback.apps == ["/fake/应用F.app"] && folderFallback.pageStarts == nil, "无标题文件夹回退为成员显示名")
        precondition(imported.hidden == [pathA] && imported.aliases == [pathA: "甲"], "仅保留导入应用中仍存在的隐藏与别名元数据")
        precondition(imported.lastOpened == [pathA: Date(timeIntervalSince1970: 42)], "仅保留导入应用的使用时间")
        precondition(imported.columns == 5 && imported.rows == 4 && imported.iconSize == 88 && imported.scrolling &&
                     !imported.hideDock && imported.hideNames && imported.dimming == 0.42 && imported.hotCorner == "tr" &&
                     imported.screen == "main" && imported.shortcut == "off" && imported.resetPageDelay == 5, "保留当前外观与其他设置")

        let unmatched = LegacyLaunchpadSnapshot(pages: [[.application(LegacyLaunchpadApp(title: "未装", bundleID: "none"))]])
        do {
            _ = try LegacyLaunchpad.convert(unmatched, base: Layout()) { _ in nil }
            fatalError("没有任何匹配应用时应报错")
        } catch LayoutError.invalid { }

        let folderOnly = LegacyLaunchpadSnapshot(pages: [[
            .folder(name: "空组", pages: [[LegacyLaunchpadApp(title: "未装", bundleID: "x")]]),
            .application(LegacyLaunchpadApp(title: "已装", bundleID: "ok"))
        ]])
        let folderResult = try LegacyLaunchpad.convert(folderOnly, base: Layout()) { $0.bundleID == "ok" ? "/Applications/已装.app" : nil }
        precondition(folderResult.layout.folders.isEmpty && folderResult.folderCount == 0, "成员全部未匹配的文件夹整体丢弃")
        precondition(folderResult.layout.order == ["/Applications/已装.app"] && folderResult.layout.pageStarts == nil, "裁剪空组后不残留无效分页边界")
        precondition(folderResult.skippedTitles == ["未装"], "仅记录真正未匹配的应用")

        let sparse = LegacyLaunchpadSnapshot(pages: [
            [.application(LegacyLaunchpadApp(title: "未装", bundleID: "missing"))],
            [.application(LegacyLaunchpadApp(title: "已装", bundleID: "ok"))]
        ])
        let sparseResult = try LegacyLaunchpad.convert(sparse, base: Layout()) { $0.bundleID == "ok" ? "/Applications/已装.app" : nil }
        precondition(sparseResult.layout.order == ["/Applications/已装.app"] && sparseResult.layout.pageStarts == nil && sparseResult.pageCount == 1, "首页全部未匹配时后续页成为首页")

        let noInfoURL = root.appendingPathComponent("no-dbinfo.db")
        let noInfo = try FixtureDatabase(url: noInfoURL, schema: """
        CREATE TABLE items (rowid INTEGER PRIMARY KEY ASC, uuid TEXT, flags INTEGER, type INTEGER, parent_id INTEGER NOT NULL, ordering INTEGER);
        CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title TEXT, bundleid TEXT);
        """)
        try noInfo.exec("""
        INSERT INTO items (rowid, uuid, type, parent_id, ordering) VALUES (1, 'ROOTPAGE', 1, 0, 0), (10, 'PAGE', 3, 1, 1), (100, 'APP', 4, 10, 1);
        INSERT INTO apps (item_id, title, bundleid) VALUES (100, '应用', 'local.test.a');
        """)
        let noInfoSnapshot = try LegacyLaunchpad.load(from: noInfoURL)
        precondition(noInfoSnapshot.pages == [[.application(LegacyLaunchpadApp(title: "应用", bundleID: "local.test.a"))]], "缺少 dbinfo 与 groups 时仍可按 ROOTPAGE 回退解析")

        let textURL = root.appendingPathComponent("not-a-database.db")
        try Data("not sqlite".utf8).write(to: textURL)
        do {
            _ = try LegacyLaunchpad.load(from: textURL)
            fatalError("非数据库文件应报错")
        } catch LayoutError.invalid { }

        let emptyURL = root.appendingPathComponent("empty.db")
        let emptyDB = try FixtureDatabase(url: emptyURL)
        try emptyDB.exec("INSERT INTO items (rowid, uuid, type, parent_id, ordering) VALUES (5, 'ROOTPAGE_VERS', 1, 0, 0);")
        do {
            _ = try LegacyLaunchpad.load(from: emptyURL)
            fatalError("缺少根页面应报错")
        } catch LayoutError.invalid { }

        try checkResolver(root: root)

        print("PASS: legacy Launchpad SQLite parsing, tree extraction, ordering, folders, explicit page boundaries, duplicate/skip handling, settings preservation, invalid database rejection and app resolution")
    }

    static func makeMainFixture(at url: URL) throws {
        let db = try FixtureDatabase(url: url)
        try db.exec("INSERT INTO dbinfo VALUES ('launchpad_root', '1');")
        try db.exec("""
        INSERT INTO items (rowid, uuid, type, parent_id, ordering) VALUES
        (1, 'ROOTPAGE', 1, 0, 0),
        (2, 'HOLDINGPAGE', 3, 1, 0),
        (4, 'HOLDINGPAGE_DB', 3, 3, 0),
        (5, 'ROOTPAGE_VERS', 1, 0, 0),
        (6, 'HOLDINGPAGE_VERS', 3, 5, 0),
        (10, 'PAGE-1', 3, 1, 1),
        (20, 'PAGE-2', 3, 1, 2),
        (30, 'PAGE-3', 3, 1, 3),
        (100, 'APP-A', 4, 10, 1),
        (101, 'FOLDER-1', 2, 10, 2),
        (102, 'APP-B', 4, 10, 3),
        (103, 'ORPHAN-APP', 4, 999, 0),
        (110, 'FOLDER-1-PAGE-1', 3, 101, 1),
        (111, 'FOLDER-1-PAGE-2', 3, 101, 2),
        (120, 'APP-C', 4, 110, 1),
        (121, 'APP-MISSING', 4, 110, 2),
        (123, 'APP-NO-ROW', 4, 110, 3),
        (122, 'APP-D', 4, 111, 1),
        (200, 'APP-E', 4, 20, 1),
        (201, 'FOLDER-2', 2, 20, 2),
        (210, 'FOLDER-2-PAGE-1', 3, 201, 1),
        (211, 'APP-F', 4, 210, 1),
        (212, 'APP-UNKNOWN', 4, 20, 3),
        (220, 'APP-A-DUPLICATE', 4, 20, 4),
        (300, 'APP-UNMATCHED-2', 4, 30, 1);
        INSERT INTO apps (item_id, title, bundleid) VALUES
        (100, '应用A', 'local.test.a'),
        (102, '应用B', 'local.test.b'),
        (120, '应用C', 'local.test.c'),
        (121, '缺失应用', 'local.test.missing'),
        (122, '应用D', 'local.test.d'),
        (200, '应用E', 'local.test.e'),
        (211, '应用F', 'local.test.f'),
        (212, '未知应用', 'local.test.unknown'),
        (220, '应用A', 'local.test.a'),
        (300, '不存在应用二', 'local.test.unmatched2');
        INSERT INTO groups (item_id, title) VALUES (101, '工具'), (201, '');
        """)
    }

    static func checkResolver(root: URL) throws {
        func makeApp(_ name: String, _ bundleID: String) throws -> String {
            let url = root.appendingPathComponent(name + ".app")
            let contents = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundlePackageType": "APPL", "CFBundleName": name]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            return url.path
        }
        func application(_ path: String, name: String) -> Application {
            Application(id: path, name: name, icon: NSImage(), added: nil, searchText: "")
        }
        let alpha = try makeApp("Alpha", "com.example.alpha")
        let beta = try makeApp("Beta", "com.example.beta")
        let external = try makeApp("External", "com.example.external")
        let one = try makeApp("One", "com.example.one")
        let two = try makeApp("Two", "com.example.two")
        let apps = [
            alpha: application(alpha, name: "阿尔法"),
            beta: application(beta, name: "Beta显示"),
            one: application(one, name: "同名"),
            two: application(two, name: "同名")
        ]
        let resolver = LegacyLaunchpadAppResolver(
            apps: apps,
            urlsForBundleIdentifier: { id in id.lowercased() == "com.example.external" ? [URL(fileURLWithPath: external)] : [] },
            isApplication: { _ in true })
        precondition(resolver.resolve(LegacyLaunchpadApp(title: "任意", bundleID: "COM.EXAMPLE.ALPHA")) == alpha, "Bundle ID 大小写不敏感匹配已扫描应用")
        precondition(resolver.resolve(LegacyLaunchpadApp(title: "阿尔法", bundleID: "")) == alpha, "空 Bundle ID 按显示名称匹配")
        precondition(resolver.resolve(LegacyLaunchpadApp(title: "Alpha", bundleID: "")) == alpha, "空 Bundle ID 按文件名匹配")
        precondition(resolver.resolve(LegacyLaunchpadApp(title: "Beta", bundleID: "com.example.wrong")) == beta, "Bundle ID 未命中时回退到唯一名称")
        precondition(resolver.resolve(LegacyLaunchpadApp(title: "External", bundleID: "com.example.external")) == external, "已扫描应用未收录时通过系统应用索引解析")
        precondition(resolver.resolve(LegacyLaunchpadApp(title: "同名", bundleID: "")) == nil, "重名应用不进行模糊匹配")
        precondition(resolver.resolve(LegacyLaunchpadApp(title: "不存在", bundleID: "")) == nil, "未知应用返回未匹配")
    }
}
