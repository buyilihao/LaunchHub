import AppKit

@main struct DockChecks {
    static func check(_ value: Bool, _ message: String) throws {
        if !value { throw LayoutError.invalid(message) }
    }
    static func rejects(_ operation: () throws -> Void) throws {
        do { try operation() }
        catch { return }
        throw LayoutError.invalid("不支持的数据未被拒绝")
    }
    static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).standardizedFileURL
        let app = root.appendingPathComponent("测试 App #1.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": "local.back2launchpad.dock-test", "CFBundleName": "Dock Test"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let spacer: [String: Any] = ["GUID": 5, "tile-type": "spacer-tile", "tile-data": ["future-value": Data([1, 2, 3])]]
        let existing: [String: Any] = ["GUID": 6, "tile-type": "file-tile", "custom": "preserve", "tile-data": ["file-data": ["_CFURLString": "/Applications/Old App.app", "_CFURLStringType": 0], "book": Data([4, 5])]]
        let original = [spacer, existing]
        let candidate = try DockIntegration.appending(app, name: "测试应用", to: original)
        try check(candidate.count == 3 && NSArray(array: Array(candidate.prefix(2))).isEqual(to: original), "添加必须保留原顺序、未知字段和书签")
        guard let data = candidate[2]["tile-data"] as? [String: Any] else { throw LayoutError.invalid("新项目数据缺失") }
        let decoded = try DockIntegration.fileURL(in: data)
        try check(decoded == app, "中文、空格和 # 的文件 URL 未往返：\(decoded.absoluteString) != \(app.absoluteString)")
        try check(data["file-type"] as? Int == 41 && data["bundle-identifier"] as? String == "local.back2launchpad.dock-test", "应用记录类型或标识错误")
        try check(try DockIntegration.contains(app, in: candidate), "未检测已有路径")
        let duplicate = try DockIntegration.appending(app, name: "另一个显示名", to: candidate)
        try check(NSArray(array: duplicate).isEqual(to: candidate), "重复添加不应更名、排序或重复写入")
        let link = root.appendingPathComponent("linked.app", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        try check(try DockIntegration.contains(link, in: candidate), "符号链接应匹配相同应用")
        let recent = [candidate[2]]
        let plan = try DockIntegration.removal(app, aliasOnly: false, lists: ["persistent-apps": candidate, "recent-apps": recent])
        let removed = try DockIntegration.removing(plan, from: candidate, key: "persistent-apps", trash: nil)
        try check(NSArray(array: removed).isEqual(to: original), "移除只影响目标，必须保留其他图标、顺序、书签和未知字段")
        try check(try DockIntegration.removing(plan, from: recent, key: "recent-apps", trash: nil).isEmpty, "最近应用列表也应清理")
        try check(try DockIntegration.removing(plan, from: original, key: "persistent-apps", trash: nil).count == original.count, "未固定的应用无需改动 Dock")
        var sameBundleCopy = candidate[2]
        var copyData = data
        copyData["file-data"] = ["_CFURLString": root.appendingPathComponent("Another Copy.app").absoluteString, "_CFURLStringType": 15]
        sameBundleCopy["GUID"] = NSNumber(value: UInt32.max)
        sameBundleCopy["tile-data"] = copyData
        let withCopy = try DockIntegration.removing(plan, from: candidate + [sameBundleCopy], key: "persistent-apps", trash: nil)
        try check(NSArray(array: withCopy).isEqual(to: original + [sameBundleCopy]), "同 Bundle Identifier 的另一路径副本不能误删")
        var linkTile = candidate[2]
        var linkData = data
        linkData["file-data"] = ["_CFURLString": link.absoluteString, "_CFURLStringType": 15]
        linkTile["GUID"] = 77; linkTile["tile-data"] = linkData
        let aliasPlan = try DockIntegration.removal(link, aliasOnly: true, lists: ["persistent-apps": candidate + [linkTile]])
        try check(NSArray(array: try DockIntegration.removing(aliasPlan, from: candidate + [linkTile], key: "persistent-apps", trash: nil)).isEqual(to: candidate), "只卸载别名时保留原应用固定项")
        let linkedPlan = try DockIntegration.removal(app, aliasOnly: false, lists: ["persistent-apps": candidate + [linkTile]])
        let relocated = root.appendingPathComponent("relocated.app")
        try FileManager.default.moveItem(at: app, to: relocated)
        try check(NSArray(array: try DockIntegration.removing(linkedPlan, from: candidate + [linkTile], key: "persistent-apps", trash: nil)).isEqual(to: original), "卸载真实应用时清理指向它的符号链接项")
        try FileManager.default.moveItem(at: relocated, to: app)
        let trash = root.appendingPathComponent("Trash/测试 App #1.app")
        var followedBookmark = candidate[2]
        var followedData = data
        followedData["file-data"] = ["_CFURLString": trash.absoluteString, "_CFURLStringType": 15]
        followedBookmark["tile-data"] = followedData
        try check(NSArray(array: try DockIntegration.removing(plan, from: original + [followedBookmark], key: "persistent-apps", trash: trash)).isEqual(to: original), "Dock 书签跟随到废纸篓后仍按预先捕获的身份清理")
        var replaced = sameBundleCopy; replaced["GUID"] = candidate[2]["GUID"]
        try rejects { _ = try DockIntegration.removing(plan, from: original + [replaced], key: "persistent-apps", trash: trash) }
        var guidless = candidate[2]; guidless.removeValue(forKey: "GUID")
        var guidlessOther = existing; guidlessOther.removeValue(forKey: "GUID")
        let mixed = original + [guidlessOther, guidless, sameBundleCopy]
        let noIDPlan = try DockIntegration.removal(app, aliasOnly: false,
            lists: ["persistent-apps": mixed, "recent-apps": [guidless]])
        let noIDRemoved = try DockIntegration.removing(noIDPlan, from: mixed, key: "persistent-apps", trash: nil)
        try check(NSArray(array: noIDRemoved).isEqual(to: original + [guidlessOther, sameBundleCopy]),
                  "缺少 GUID 的目标按路径移除，其他记录和同标识副本完整保留")
        var guidlessFollowed = followedBookmark; guidlessFollowed.removeValue(forKey: "GUID")
        try check(try DockIntegration.removing(noIDPlan, from: [guidlessFollowed], key: "recent-apps", trash: trash).isEmpty,
                  "缺少 GUID 的书签跟随应用到废纸篓后仍能清理")
        let noCapture = try DockIntegration.removal(app, aliasOnly: false, lists: ["recent-apps": []])
        try check(try DockIntegration.removing(noCapture, from: [guidlessFollowed], key: "recent-apps", trash: trash).count == 1,
                  "没有捕获目标的列表不能只凭废纸篓位置删除其他记录")
        var guidlessLink = linkTile; guidlessLink.removeValue(forKey: "GUID")
        let noIDLinkPlan = try DockIntegration.removal(app, aliasOnly: false, lists: ["persistent-apps": [guidlessLink]])
        try FileManager.default.moveItem(at: app, to: relocated)
        try check(try DockIntegration.removing(noIDLinkPlan, from: [guidlessLink], key: "persistent-apps", trash: nil).isEmpty,
                  "缺少 GUID 的符号链接失效后按卸载前捕获的路径清理")
        try FileManager.default.moveItem(at: relocated, to: app)
        let noIDAliasPlan = try DockIntegration.removal(link, aliasOnly: true, lists: ["persistent-apps": [guidless, guidlessLink]])
        try check(NSArray(array: try DockIntegration.removing(noIDAliasPlan, from: [guidless, guidlessLink], key: "persistent-apps", trash: nil)).isEqual(to: [guidless]),
                  "缺少 GUID 时卸载别名仍保留真实应用")
        let appendedWithoutID = try DockIntegration.appending(app, name: "测试应用", to: [guidlessOther])
        try check(appendedWithoutID.count == 2 && NSDictionary(dictionary: appendedWithoutID[0]).isEqual(to: guidlessOther),
                  "添加应用保留没有 GUID 的现有记录，不伪造或补写 GUID")
        var malformedID = guidless; malformedID["GUID"] = "invalid"
        try rejects { _ = try DockIntegration.applications(from: [malformedID]) }
        var malformedPath = guidless; malformedPath["tile-data"] = [:]
        try rejects { _ = try DockIntegration.applications(from: [malformedPath]) }
        try rejects { _ = try DockIntegration.applications(from: nil) }
        try rejects { _ = try DockIntegration.applications(from: "invalid") }
        try rejects { _ = try DockIntegration.applications(from: [["GUID": 1, "tile-type": "file-tile", "tile-data": [:]]]) }
        try rejects { _ = try DockIntegration.fileURL(in: ["file-data": ["_CFURLString": "https://example.com", "_CFURLStringType": 15]]) }
        try rejects { _ = try DockIntegration.fileURL(in: ["file-data": ["_CFURLString": "relative/path", "_CFURLStringType": 0]]) }
        try rejects { _ = try DockIntegration.fileURL(in: ["file-data": ["_CFURLString": "/Applications/App.app", "_CFURLStringType": 99]]) }
        try rejects { _ = try DockIntegration.appending(root, name: "folder", to: original) }
        try rejects { _ = try DockIntegration.appending(app, name: "", to: original) }
        let live = try DockIntegration.readApplications()
        let liveLists = try DockIntegration.readApplicationLists()
        try check(liveLists["persistent-apps"] != nil, "卸载预检必须读取真实固定应用列表")
        let sampleApp = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let livePlan = try DockIntegration.prepareRemoval(sampleApp, aliasOnly: false)
        for (name, entries) in liveLists {
            _ = try DockIntegration.removing(livePlan, from: entries, key: name, trash: nil)
        }
        try check(NSDictionary(dictionary: liveLists).isEqual(to: try DockIntegration.readApplicationLists()),
                  "真实系统应用卸载预检与内存清理计算不能修改程序坞配置")
        let liveData = try PropertyListSerialization.data(fromPropertyList: live, format: .binary, options: 0)
        let roundTrip = try DockIntegration.applications(from: PropertyListSerialization.propertyList(from: liveData, format: nil))
        try check(NSArray(array: live).isEqual(to: roundTrip), "实际 Dock 数据序列化不应丢失字段")
        print("PASS: append preservation, encoded paths, duplicate/symlink detection, invalid data rejection; actual Dock records read-only (\(live.count) entries). Dock was not changed or restarted.")
        print("PASS: pinned/recent removal, unknown-field preservation, alias-only boundaries, same-bundle copies, moved bookmarks, redirected-record rejection")
        print("PASS: GUID-less tiles, moved bookmarks and symlinks, malformed-field rejection, read-only system app preflight")
    }
}
