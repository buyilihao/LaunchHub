// Dock（com.apple.dock）配置集成：封装 persistent-apps 与 recent-apps 的校验、备份、增删与刷新。
// 写入前检查系统管理策略与并发变更，写后回读核对再重启 Dock 使其生效。

import AppKit

/// Dock 没有公开的插入 API。将其偏好配置结构隔离在此处，
/// 以便在修改任何设置前先报告不支持的记录格式。
enum DockIntegration {
    enum Result { case added, alreadyPresent }
    static let domain = "com.apple.dock" as CFString
    static let key = "persistent-apps" as CFString
    static let applicationKeys = ["persistent-apps", "recent-apps"]

    /// 卸载前捕获的 Dock 匹配记录快照，用于在应用移入废纸篓后仍准确识别对应图标。
    struct Removal {
        struct Record {
            let identifier: UInt64?
            let url: URL
        }
        let application: URL
        let resolved: URL
        let aliasOnly: Bool
        let records: [String: [Record]]
    }

    /// 在废纸篓移动应用包且 Dock 跟随其书签之前捕获项目身份信息。
    static func removal(_ application: URL, aliasOnly: Bool, lists: [String: [[String: Any]]]) throws -> Removal {
        guard application.isFileURL else { throw LayoutError.invalid("卸载目标必须是本地文件") }
        let target = application.standardizedFileURL
        let resolved = target.resolvingSymlinksInPath()
        var records: [String: [Removal.Record]] = [:]
        for (name, list) in lists {
            let entries = try applications(from: list)
            var matching: [Removal.Record] = []
            for entry in entries where entry["tile-type"] as? String == "file-tile" {
                let url = try fileURL(in: entry["tile-data"] as! [String: Any])
                if url == target || (!aliasOnly && url.resolvingSymlinksInPath() == resolved) {
                    matching.append(.init(identifier: (entry["GUID"] as? NSNumber)?.uint64Value, url: url))
                }
            }
            records[name] = matching
        }
        return Removal(application: target, resolved: resolved, aliasOnly: aliasOnly, records: records)
    }

    static func removing(_ removal: Removal, from entries: [[String: Any]], key: String, trash: URL?) throws -> [[String: Any]] {
        try applications(from: entries).filter { entry in
            guard entry["tile-type"] as? String == "file-tile" else { return true }
            let url = try fileURL(in: entry["tile-data"] as! [String: Any])
            let matches = url == removal.application || (!removal.aliasOnly && url.resolvingSymlinksInPath() == removal.resolved)
            let captured = removal.records[key] ?? []
            if let identifier = (entry["GUID"] as? NSNumber)?.uint64Value,
               let record = captured.first(where: { $0.identifier == identifier }) {
                // 捕获的符号链接可能因目标已移动而悬空，其未变动的原始路径仍可识别同一 Dock 项。
                guard matches || url == record.url || url == trash?.standardizedFileURL else {
                    throw LayoutError.invalid("待移除的程序坞项目已指向其他位置，未修改该列表")
                }
                return false
            }
            // Dock 可能包含没有 GUID 的文件项：移动后仍可通过已捕获路径识别悬空符号链接，
            // 并通过执行器返回的精确废纸篓路径识别跟随跳转的书签。
            let capturedPath = captured.contains { $0.url == url }
            let followedToTrash = !captured.isEmpty && url == trash?.standardizedFileURL
            return !(matches || capturedPath || followedToTrash)
        }
    }

    static func readApplicationLists() throws -> [String: [[String: Any]]] {
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw LayoutError.invalid("无法同步程序坞配置")
        }
        var lists: [String: [[String: Any]]] = [:]
        for name in applicationKeys {
            let value = CFPreferencesCopyValue(name as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            // 当 Dock 没有最近使用的应用时，recent-apps 键为可选项。
            if name == "recent-apps", value == nil { continue }
            lists[name] = try applications(from: value)
        }
        return lists
    }

    /// 卸载前预捕获匹配的 Dock 项，并提前拒绝受系统管理策略（MDM）强制锁定的列表。
    static func prepareRemoval(_ application: URL, aliasOnly: Bool) throws -> Removal {
        let plan = try removal(application, aliasOnly: aliasOnly, lists: readApplicationLists())
        for (name, records) in plan.records where !records.isEmpty {
            guard !CFPreferencesAppValueIsForced(name as CFString, domain) else {
                throw LayoutError.invalid("程序坞应用列表由系统管理策略控制，无法移除图标")
            }
        }
        return plan
    }

    /// 执行 Dock 图标移除：备份原配置、校验期间未并发变动、写入并回读核对后重启 Dock。
    @MainActor static func remove(_ removal: Removal, trash: URL?, backupURL: URL) throws {
        let before = try readApplicationLists()
        var changes: [String: [[String: Any]]] = [:]
        for (name, entries) in before {
            let after = try removing(removal, from: entries, key: name, trash: trash)
            if !NSArray(array: entries).isEqual(to: after) { changes[name] = after }
        }
        guard !changes.isEmpty else { return }
        for name in changes.keys {
            guard !CFPreferencesAppValueIsForced(name as CFString, domain) else {
                throw LayoutError.invalid("程序坞应用列表由系统管理策略控制，无法移除图标")
            }
        }
        guard let dock = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.dock" }) else {
            throw LayoutError.invalid("程序坞进程未运行，配置未修改")
        }
        let backup = try PropertyListSerialization.data(fromPropertyList: before, format: .binary, options: 0)
        try FileManager.default.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try backup.write(to: backupURL, options: .atomic)
        guard NSDictionary(dictionary: before).isEqual(to: try readApplicationLists()) else {
            throw LayoutError.invalid("程序坞配置刚刚发生变化，未覆盖新的列表")
        }
        for (name, entries) in changes {
            CFPreferencesSetValue(name as CFString, entries as CFArray, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw LayoutError.invalid("程序坞配置写入未确认；原列表保存在 \(backupURL.path)")
        }
        let saved = try readApplicationLists()
        for (name, entries) in changes {
            guard let actual = saved[name], NSArray(array: entries).isEqual(to: actual) else {
                throw LayoutError.invalid("程序坞配置写入后的核对不一致；原列表保存在 \(backupURL.path)")
            }
        }
        guard dock.terminate() else {
            throw LayoutError.invalid("程序坞图标配置已移除，但程序坞未接受刷新请求。注销并重新登录后生效。")
        }
    }

    static func readApplications() throws -> [[String: Any]] {
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw LayoutError.invalid("无法同步程序坞配置")
        }
        return try applications(from: CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
    }

    static func applications(from value: Any?) throws -> [[String: Any]] {
        guard let entries = value as? [[String: Any]] else {
            throw LayoutError.invalid("程序坞应用列表缺失或格式不受支持")
        }
        for entry in entries {
            guard let kind = entry["tile-type"] as? String, !kind.isEmpty,
                  let data = entry["tile-data"] as? [String: Any] else {
                throw LayoutError.invalid("程序坞项目格式不受支持")
            }
            if let identifier = entry["GUID"], !(identifier is NSNumber) {
                throw LayoutError.invalid("程序坞项目 GUID 格式不受支持")
            }
            if kind == "file-tile" { _ = try fileURL(in: data) }
        }
        return entries
    }

    /// 解析 Dock file-data 路径：_CFURLStringType 为 0 表示 POSIX 路径，15 表示 file:// URL。
    static func fileURL(in data: [String: Any]) throws -> URL {
        guard let file = data["file-data"] as? [String: Any],
              let value = file["_CFURLString"] as? String,
              let type = file["_CFURLStringType"] as? Int else {
            throw LayoutError.invalid("程序坞应用路径格式不受支持")
        }
        switch type {
        case 0 where value.hasPrefix("/"): return URL(fileURLWithPath: value).standardizedFileURL
        case 15:
            guard let url = URL(string: value), url.isFileURL, !url.path.isEmpty else {
                throw LayoutError.invalid("程序坞包含无效的文件 URL")
            }
            return url.standardizedFileURL
        default: throw LayoutError.invalid("程序坞应用路径类型不受支持（\(type)）")
        }
    }

    static func contains(_ url: URL, in entries: [[String: Any]]) throws -> Bool {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        for entry in entries where entry["tile-type"] as? String == "file-tile" {
            guard let data = entry["tile-data"] as? [String: Any] else {
                throw LayoutError.invalid("程序坞应用数据缺失")
            }
            if try fileURL(in: data).resolvingSymlinksInPath() == target { return true }
        }
        return false
    }

    static func appending(_ url: URL, name: String, to entries: [[String: Any]]) throws -> [[String: Any]] {
        let entries = try applications(from: entries)
        guard url.isFileURL, !name.isEmpty,
              try url.resourceValues(forKeys: [.isApplicationKey]).isApplication == true else {
            throw LayoutError.invalid("添加到程序坞的目标必须是现存应用")
        }
        if try contains(url, in: entries) { return entries }
        let identifiers = Set(entries.compactMap { ($0["GUID"] as? NSNumber)?.uint32Value })
        var identifier = UInt32.random(in: 1...UInt32.max)
        while identifiers.contains(identifier) { identifier = UInt32.random(in: 1...UInt32.max) }
        var data: [String: Any] = [
            "file-data": ["_CFURLString": url.standardizedFileURL.absoluteString, "_CFURLStringType": 15],
            "file-label": name, "file-type": 41
        ]
        if let bundleID = Bundle(url: url)?.bundleIdentifier { data["bundle-identifier"] = bundleID }
        return entries + [["GUID": NSNumber(value: identifier), "tile-type": "file-tile", "tile-data": data]]
    }

    /// 将应用追加到 Dock 的 persistent-apps：先备份并防并发覆盖，写后核对一致再重启 Dock。
    @MainActor static func add(_ url: URL, name: String, backupURL: URL) throws -> Result {
        guard !CFPreferencesAppValueIsForced(key, domain) else {
            throw LayoutError.invalid("程序坞应用列表由系统管理策略控制，无法修改")
        }
        let before = try readApplications()
        let after = try appending(url, name: name, to: before)
        if NSArray(array: before).isEqual(to: after) { return .alreadyPresent }
        guard let dock = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.dock" }) else {
            throw LayoutError.invalid("程序坞进程未运行，配置未修改")
        }
        let backup = try PropertyListSerialization.data(fromPropertyList: ["persistent-apps": before], format: .binary, options: 0)
        try FileManager.default.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try backup.write(to: backupURL, options: .atomic)
        guard NSArray(array: before).isEqual(to: try readApplications()) else {
            throw LayoutError.invalid("程序坞配置刚刚发生变化，请重新添加")
        }
        // 仅写入此键，保留其他 Dock 设置以及所有既有图标字段。
        CFPreferencesSetValue(key, after as CFArray, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw LayoutError.invalid("程序坞配置写入未确认；原应用列表保存在 \(backupURL.path)")
        }
        guard NSArray(array: after).isEqual(to: try readApplications()) else {
            throw LayoutError.invalid("程序坞配置写入后的核对不一致；原应用列表保存在 \(backupURL.path)")
        }
        guard dock.terminate() else {
            throw LayoutError.invalid("应用已写入程序坞配置，但程序坞未接受刷新请求。注销并重新登录后生效。")
        }
        return .added
    }
}
