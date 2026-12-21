// 应用卸载扫描与废纸篓移除执行器：基于 Bundle ID 与签名应用组发现关联数据，并通过 inode 校验防替换。

import Foundation
import Security
import Darwin

/// 卸载扫描结果的数据分类。
enum UninstallCategory: String, CaseIterable, Identifiable {
    case application = "应用文件", support = "应用支持", cache = "缓存", preferences = "偏好设置"
    case container = "沙盒数据", group = "共享容器", http = "HTTP 存储", webkit = "WebKit 数据", saved = "保存的状态", logs = "日志", scripts = "应用脚本", agents = "启动代理"
    var id: String { rawValue }
}
/// 基于 lstat 的设备号与 inode 身份（不跟随符号链接），用于执行移入废纸篓前防范 TOCTOU 替换。
struct FileIdentity: Equatable {
    let device: Int32
    let inode: UInt64
    static func read(_ url: URL) throws -> (FileIdentity, stat) {
        var value = stat()
        guard lstat(url.path, &value) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: url.path]) }
        return (FileIdentity(device: value.st_dev, inode: value.st_ino), value)
    }
}
struct UninstallItem: Identifiable {
    let url: URL
    let category: UninstallCategory
    let identity: FileIdentity
    let bytes: Int64?
    let note: String?
    let selectedByDefault: Bool
    var id: String { url.path }
}
struct UninstallScan {
    let application: URL
    let name: String
    let aliasOnly: Bool
    var items: [UninstallItem]
    var issues: [String]
}
/// 卸载扫描覆盖的系统与用户目录集合（含 Darwin 私有缓存与临时目录）。
struct UninstallLocations {
    var home: URL = FileManager.default.homeDirectoryForCurrentUser
    var sharedLibrary: URL = URL(fileURLWithPath: "/Library")
    var userCache: URL
    var userTemporary: URL
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, sharedLibrary: URL = URL(fileURLWithPath: "/Library"), userCache: URL? = nil, userTemporary: URL? = nil) throws {
        self.home = home; self.sharedLibrary = sharedLibrary
        func directory(_ key: Int32) throws -> URL {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            guard confstr(key, &buffer, buffer.count) > 0 else { throw LayoutError.invalid("无法确定用户缓存或临时目录") }
            return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
        }
        self.userCache = try userCache ?? directory(_CS_DARWIN_USER_CACHE_DIR)
        self.userTemporary = try userTemporary ?? directory(_CS_DARWIN_USER_TEMP_DIR)
    }
}
/// 应用关联文件扫描器：替身/符号链接仅扫描自身；实体应用包按 Bundle ID 与代码签名应用组扩展扫描。
struct UninstallScanner {
    let locations: UninstallLocations
    func scan(_ application: URL) throws -> UninstallScan {
        let application = application.standardizedFileURL
        let values = try application.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
        let alias = values.isAliasFile == true || values.isSymbolicLink == true
        let name = application.deletingPathExtension().lastPathComponent
        var result = UninstallScan(application: application, name: name, aliasOnly: alias, items: [], issues: [])
        var seen = Set<String>()
        func add(_ url: URL, _ category: UninstallCategory, note: String? = nil, selected: Bool = true) throws {
            try Task.checkCancellation()
            let url = url.standardizedFileURL
            guard seen.insert(url.path).inserted else { return }
            let identity: FileIdentity
            do { identity = try FileIdentity.read(url).0 }
            catch let error as NSError where error.domain == NSPOSIXErrorDomain && (error.code == Int(ENOENT) || error.code == Int(ENOTDIR)) { return }
            catch { result.issues.append("\(url.path)：\(error.localizedDescription)"); return }
            do {
                let bytes = try size(url)
                result.items.append(UninstallItem(url: url, category: category, identity: identity, bytes: bytes, note: note, selectedByDefault: selected))
            } catch is CancellationError { throw CancellationError() }
            catch {
                result.items.append(UninstallItem(url: url, category: category, identity: identity, bytes: nil, note: "无法完整统计：\(error.localizedDescription)", selectedByDefault: false))
                result.issues.append("\(url.path)：\(error.localizedDescription)")
            }
        }
        try add(application, .application)
        guard result.items.contains(where: { $0.url == application }) else { throw LayoutError.invalid("无法读取待卸载应用：\(application.path)") }
        if alias { return result }
        guard let bundle = Bundle(url: application), let identifier = bundle.bundleIdentifier,
              !identifier.isEmpty, identifier != ".", identifier != "..", !identifier.contains("/"), !identifier.contains("\\") else { throw LayoutError.invalid("应用缺少有效的 Bundle Identifier，不能确认关联文件归属") }
        let library = locations.home.appendingPathComponent("Library", isDirectory: true)
        for root in [library, locations.sharedLibrary] {
            for (directory, category) in [("Application Support",UninstallCategory.support), ("Caches",.cache), ("HTTPStorages",.http), ("WebKit",.webkit), ("Logs",.logs), ("Containers",.container), ("Application Scripts",.scripts)] {
                try add(root.appendingPathComponent(directory).appendingPathComponent(identifier), category)
            }
            try add(root.appendingPathComponent("HTTPStorages/\(identifier).binarycookies"), .http)
            try add(root.appendingPathComponent("Preferences/\(identifier).plist"), .preferences)
            try add(root.appendingPathComponent("Saved Application State/\(identifier).savedState"), .saved)
            try add(root.appendingPathComponent("LaunchAgents/\(identifier).plist"), .agents, note: "请确认该代理仅供此应用使用", selected: false)
            if name != identifier {
                try add(root.appendingPathComponent("Application Support").appendingPathComponent(name), .support, note: "按应用名称匹配，请确认归属", selected: false)
                try add(root.appendingPathComponent("Logs").appendingPathComponent(name), .logs, note: "按应用名称匹配，请确认归属", selected: false)
            }
        }
        for root in [locations.userCache, locations.userTemporary] { try add(root.appendingPathComponent(identifier), .cache) }
        do {
            for group in try applicationGroups(application) {
                try add(library.appendingPathComponent("Group Containers").appendingPathComponent(group), .group, note: "可能与同系列应用共享", selected: false)
                try add(library.appendingPathComponent("Application Scripts").appendingPathComponent(group), .scripts, note: "共享应用组脚本", selected: false)
            }
        } catch is CancellationError { throw CancellationError() }
        catch { result.issues.append("读取应用组声明失败：\(error.localizedDescription)") }
        return result
    }
    /// 读取应用静态代码签名中的 com.apple.security.application-groups 声明。
    private func applicationGroups(_ url: URL) throws -> [String] {
        var code: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard created == errSecSuccess, let code else { throw LayoutError.invalid("签名对象创建失败（\(created)）") }
        var information: CFDictionary?
        let status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        guard status == errSecSuccess else { throw LayoutError.invalid("读取签名失败（\(status)）") }
        guard let information = information as? [String: Any] else { throw LayoutError.invalid("签名信息格式无效") }
        // 已签名但未包含该 entitlement 的应用不声明任何共享应用组。
        guard let entitlements = information[kSecCodeInfoEntitlementsDict as String] as? [String: Any], let value = entitlements["com.apple.security.application-groups"] else { return [] }
        guard let groups = value as? [String], groups.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") }) else { throw LayoutError.invalid("应用组声明格式无效") }
        return groups
    }
    private func size(_ url: URL) throws -> Int64 {
        try Task.checkCancellation()
        let (_, info) = try FileIdentity.read(url)
        if info.st_mode & S_IFMT != S_IFDIR { return info.st_size }
        var total: Int64 = 0
        for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) { total += try size(child) }
        return total
    }
}
struct UninstallOutcome {
    struct Moved { let original: URL; let trash: URL? }
    var moved: [Moved] = []
    var failures: [String] = []
}
enum UninstallExecutor {
    /// Dock 清理仅在确认应用本体已移入废纸篓后执行，不适用于纯数据清理或移动失败场景，
    /// 同时保留部分失败的错误汇总语义。
    static func finishDockCleanup(_ outcome: inout UninstallOutcome, application: URL, remove: (URL?) throws -> Void) {
        guard let moved = outcome.moved.first(where: { $0.original.standardizedFileURL == application.standardizedFileURL }) else { return }
        do { try remove(moved.trash) }
        catch { outcome.failures.append("应用已移到废纸篓，但移除程序坞图标失败：\(error.localizedDescription)") }
    }
    /// 将所选扫描项移入废纸篓：整批前与逐项前双重校验 FileIdentity，并过滤被父目录覆盖的子路径。
    static func moveToTrash(_ selection: Set<String>, scan: UninstallScan) throws -> UninstallOutcome {
        guard !selection.isEmpty, selection.isSubset(of: Set(scan.items.map(\.id))) else { throw LayoutError.invalid("卸载选择不属于当前扫描结果") }
        let selected = scan.items.filter { selection.contains($0.id) }
        // 开始批处理前先校验所有选中对象的设备号与 inode 身份。
        for item in selected {
            guard try FileIdentity.read(item.url).0 == item.identity else { throw LayoutError.invalid("文件已被替换，请重新扫描：\(item.url.path)") }
        }
        let roots = selected.filter { item in !selected.contains { other in other.id != item.id && item.id.hasPrefix(other.id + "/") } }
        var outcome = UninstallOutcome()
        for item in roots {
            do {
                guard try FileIdentity.read(item.url).0 == item.identity else { throw LayoutError.invalid("文件已被替换，请重新扫描") }
                var destination: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &destination)
                outcome.moved.append(.init(original: item.url, trash: destination as URL?))
            } catch { outcome.failures.append("\(item.url.path)：\(error.localizedDescription)") }
        }
        return outcome
    }
}
